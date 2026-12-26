let graph_count = 4
let job_count = 3_000
let worker_count = 16
let failure_count = 12
let longest_job = 60
let reach = 200
let cool_down = 5

type job = { duration : int; dependencies : int list; successors : int list }

let draw_jobs rng =
  let durations = Array.init job_count (fun _ -> 1 + Rng.below rng longest_job) in
  let order = Array.init job_count Fun.id in
  for k = job_count - 1 downto 1 do
    let other = Rng.below rng (k + 1) in
    let id = order.(k) in
    order.(k) <- order.(other);
    order.(other) <- id
  done;
  let dependencies = Array.make job_count [] in
  let successors = Array.make job_count [] in
  for k = 1 to job_count - 1 do
    let id = order.(k) in
    for _ = 1 to Rng.below rng 5 do
      let dependency = order.(k - 1 - Rng.below rng (Int.min k reach)) in
      if not (List.exists (fun known -> known = dependency) dependencies.(id)) then begin
        dependencies.(id) <- dependency :: dependencies.(id);
        successors.(dependency) <- id :: successors.(dependency)
      end
    done
  done;
  Array.init job_count (fun id ->
      { duration = durations.(id); dependencies = dependencies.(id); successors = List.rev successors.(id) })

let count_dependencies jobs = Array.map (fun job -> List.length job.dependencies) jobs

(** Takes a job off the dependencies that its successors still miss, and calls [ready] with those that miss no more. *)
let complete jobs missing id ready =
  List.iter
    (fun successor ->
      missing.(successor) <- missing.(successor) - 1;
      if missing.(successor) = 0 then ready successor)
    jobs.(id).successors

(** The topological order from its end: every job comes after all that depend on it. *)
let reverse_topological_order jobs =
  let missing = count_dependencies jobs in
  let queue = Queue.create () in
  let add id = Queue.add id queue in
  Array.iteri (fun id count -> if count = 0 then add id) missing;
  let rec take order =
    match Queue.take_opt queue with
    | None -> order
    | Some id ->
        complete jobs missing id add;
        take (id :: order)
  in
  take []

(** For each job, the longest path from its start to the end of the graph. *)
let rank_jobs jobs =
  let ranks = Array.make (Array.length jobs) 0 in
  List.iter
    (fun id ->
      let { duration; successors; _ } = jobs.(id) in
      ranks.(id) <- duration + List.fold_left (fun longest successor -> Int.max longest ranks.(successor)) 0 successors)
    (reverse_topological_order jobs);
  ranks

(** The highest rank first, then the lowest id. *)
let compare_ranks ranks a b = match Int.compare ranks.(b) ranks.(a) with 0 -> Int.compare a b | order -> order

let critical_path jobs ranks =
  let first a b = if compare_ranks ranks a b <= 0 then a else b in
  let rec follow = function
    | [] -> []
    | id :: others ->
        let next = List.fold_left first id others in
        next :: follow jobs.(next).successors
  in
  follow (List.init (Array.length jobs) Fun.id)

type placement = { worker : int; start : int; finish : int }

(** The slot of a run that failed belongs to no job. *)
type slot = { from : int; until : int; job : int option }

type plan = {
  jobs : job array;
  ranks : int array;
  placements : placement array;  (** where each job runs *)
  timelines : slot Dynarray.t array;  (** the slots of each worker, by time *)
}

let length plan = Array.fold_left (fun latest placement -> Int.max latest placement.finish) 0 plan.placements

type ready_job = { rank : int; id : int }

module Ready = Pqueue.MakeMin (struct
  type t = ready_job

  let compare a b = match Int.compare b.rank a.rank with 0 -> Int.compare a.id b.id | order -> order
end)

type run = { ends_at : int; on : int; runs : int }

module Running = Pqueue.MakeMin (struct
  type t = run

  let compare a b = match Int.compare a.ends_at b.ends_at with 0 -> Int.compare a.on b.on | order -> order
end)

module Free = Pqueue.MakeMin (Int)

let schedule_all plan =
  let missing = count_dependencies plan.jobs in
  let ready = Ready.create () in
  let add_ready id = Ready.add ready { rank = plan.ranks.(id); id } in
  Array.iteri (fun id count -> if count = 0 then add_ready id) missing;
  let running = Running.create () in
  let free = Free.of_list (List.init worker_count Fun.id) in
  let start now worker id =
    let finish = now + plan.jobs.(id).duration in
    Dynarray.add_last plan.timelines.(worker) { from = now; until = finish; job = Some id };
    plan.placements.(id) <- { worker; start = now; finish };
    Running.add running { ends_at = finish; on = worker; runs = id }
  in
  let rec start_ready now =
    match (Free.min_elt free, Ready.min_elt ready) with
    | Some worker, Some { id; _ } ->
        Free.remove_min free;
        Ready.remove_min ready;
        start now worker id;
        start_ready now
    | _ -> ()
  in
  let rec finish_all now =
    match Running.min_elt running with
    | Some { ends_at; on; runs } when ends_at = now ->
        Running.remove_min running;
        Free.add free on;
        complete plan.jobs missing runs add_ready;
        finish_all now
    | _ -> ()
  in
  let rec advance now =
    start_ready now;
    match Running.min_elt running with
    | None -> ()
    | Some { ends_at; _ } ->
        finish_all ends_at;
        advance ends_at
  in
  advance 0

let make_plan jobs ranks =
  let placements = Array.make (Array.length jobs) { worker = 0; start = 0; finish = 0 } in
  let plan = { jobs; ranks; placements; timelines = Array.init worker_count (fun _ -> Dynarray.create ()) } in
  schedule_all plan;
  plan

module Ids = Hashtbl.Make (Int)

(** The job and all that depend on it, directly or not. *)
let with_dependants jobs id =
  let seen = Ids.create 64 in
  let queue = Queue.create () in
  let visit id =
    if not (Ids.mem seen id) then begin
      Ids.add seen id ();
      Queue.add id queue
    end
  in
  visit id;
  while not (Queue.is_empty queue) do
    List.iter visit jobs.(Queue.take queue).successors
  done;
  seen

(** The index of the first slot that ends after a minute. *)
let first_ending_after slots minute =
  let rec search low high =
    if low = high then low
    else
      let middle = (low + high) / 2 in
      if (Dynarray.get slots middle).until <= minute then search (middle + 1) high else search low middle
  in
  search 0 (Dynarray.length slots)

let insert slots at slot =
  let moved = Dynarray.length slots - at in
  Dynarray.add_last slots slot;
  Dynarray.blit ~src:slots ~src_pos:at ~dst:slots ~dst_pos:(at + 1) ~len:moved;
  Dynarray.set slots at slot

type gap = { opens_at : int; at : int }

(** The earliest gap of a worker, and the index of the slot after it. *)
let find_gap slots earliest duration =
  let rec search opens_at at =
    if at = Dynarray.length slots then { opens_at; at }
    else
      let { from; until; _ } = Dynarray.get slots at in
      if from < opens_at + duration then search until (at + 1) else { opens_at; at }
  in
  search earliest (first_ending_after slots earliest)

let place_in_gap plan id not_before =
  let { duration; dependencies; _ } = plan.jobs.(id) in
  let earliest = List.fold_left (fun latest d -> Int.max latest plan.placements.(d).finish) not_before dependencies in
  let gaps = Array.map (fun slots -> find_gap slots earliest duration) plan.timelines in
  let worker = ref 0 in
  Array.iteri (fun other gap -> if gap.opens_at < gaps.(!worker).opens_at then worker := other) gaps;
  let worker = !worker in
  let { opens_at = start; at } = gaps.(worker) in
  let finish = start + duration in
  insert plan.timelines.(worker) at { from = start; until = finish; job = Some id };
  plan.placements.(id) <- { worker; start; finish }

type failure = { failed : int; replanned : int }

(** Fails what the worker runs now, if anything. *)
let fail plan worker now =
  let slots = plan.timelines.(worker) in
  let is_running slot = slot.from <= now && now < slot.until in
  match Dynarray.find_index is_running slots with
  | None -> None
  | Some at -> (
      let slot = Dynarray.get slots at in
      match slot.job with
      | None -> None
      | Some failed ->
          Dynarray.set slots at { slot with until = now; job = None };
          let affected = with_dependants plan.jobs failed in
          let stays slot = match slot.job with None -> true | Some job -> not (Ids.mem affected job) in
          Array.iteri (fun w slots -> plan.timelines.(w) <- Dynarray.filter stays slots) plan.timelines;
          (* A job ranks above all that depends on it, so its own dependencies are always placed first. *)
          Ids.to_seq_keys affected |> List.of_seq
          |> List.sort (compare_ranks plan.ranks)
          |> List.iter (fun id -> place_in_gap plan id (if id = failed then now + cool_down else now));
          Some { failed; replanned = Ids.length affected })

let hash_placements hash plan =
  Array.iter
    (fun { worker; start; _ } ->
      Hash.add hash worker;
      Hash.add hash start)
    plan.placements

let hash_graph hash rng =
  let jobs = draw_jobs rng in
  let ranks = rank_jobs jobs in
  let path = critical_path jobs ranks in
  Hash.add hash ranks.(List.hd path);
  List.iter (Hash.add hash) path;
  let plan = make_plan jobs ranks in
  let first_length = length plan in
  Hash.add hash first_length;
  hash_placements hash plan;
  let now = ref 0 in
  for _ = 1 to failure_count do
    now := !now + 1 + Rng.below rng (first_length / failure_count);
    match fail plan (Rng.below rng worker_count) !now with
    | None -> Hash.add hash 0
    | Some { failed; replanned } ->
        Hash.add hash replanned;
        Hash.add hash failed;
        Hash.add hash (length plan)
  done;
  hash_placements hash plan

let () =
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to graph_count do
        hash_graph hash rng
      done;
      Hash.value hash)
