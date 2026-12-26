module By_name = Hashtbl.Make (String)
module By_id = Hashtbl.Make (Int)

let bids = 240_000
let notices_per_iteration = 200_000
let campaign_count = 40
let reasons = 4

(* Times are in milliseconds. *)
let minute_ms = 60_000
let dedupe_ms = 10 * minute_ms
let join_ms = 15 * minute_ms

type detail = Win of { price_cents : int } | Loss of { reason : int } | Play of { seconds : int }
type notice = { id : string; bid : string; campaign : int; at : int; arrived_at : int; detail : detail }

type sums = {
  mutable wins : int;
  mutable spend_cents : int;
  losses : int array;  (** by reason *)
  mutable plays : int;
  mutable seconds : int;
  mutable pairs : int;
  mutable paired_cents : int;
  mutable delay_ms : int;  (** from win to play, summed over the pairs *)
}

let no_sums () =
  {
    wins = 0;
    spend_cents = 0;
    losses = Array.make reasons 0;
    plays = 0;
    seconds = 0;
    pairs = 0;
    paired_cents = 0;
    delay_ms = 0;
  }

(* --- The pipeline *)

type pipeline = {
  hash : Hash.t;
  lateness : int;
  known : unit By_name.t;
  known_by_arrival : notice Queue.t;
  waiting : notice By_name.t;  (** by bid: the half of a pair that came first *)
  waiting_by_arrival : notice Queue.t;
  windows : sums By_id.t By_id.t;  (** by minute, then campaign *)
  mutable first_open : int;  (** the minutes before this one are closed *)
  mutable duplicates : int;
  mutable late : int;
  unplayed : int array;
  orphaned : int array;
}

let make_pipeline lateness =
  {
    hash = Hash.create ();
    lateness;
    known = By_name.create 1024;
    known_by_arrival = Queue.create ();
    waiting = By_name.create 1024;
    waiting_by_arrival = Queue.create ();
    windows = By_id.create 64;
    first_open = 0;
    duplicates = 0;
    late = 0;
    unplayed = Array.make campaign_count 0;
    orphaned = Array.make campaign_count 0;
  }

(** Takes the notices that arrived by then out of a queue. *)
let rec drain queue until drop =
  match Queue.peek_opt queue with
  | Some notice when notice.arrived_at <= until ->
      ignore (Queue.pop queue);
      drop notice;
      drain queue until drop
  | _ -> ()

let forget_ids pipeline until =
  drain pipeline.known_by_arrival until (fun notice -> By_name.remove pipeline.known notice.id)

let give_up pipeline until =
  let drop notice =
    match By_name.find_opt pipeline.waiting notice.bid with
    | Some held when held == notice ->
        By_name.remove pipeline.waiting notice.bid;
        let given_up = match notice.detail with Win _ -> pipeline.unplayed | Loss _ | Play _ -> pipeline.orphaned in
        given_up.(notice.campaign) <- given_up.(notice.campaign) + 1
    (* It has found its other half since. *)
    | _ -> ()
  in
  drain pipeline.waiting_by_arrival until drop

let window_of pipeline minute =
  match By_id.find_opt pipeline.windows minute with
  | Some window -> window
  | None ->
      let window = By_id.create 64 in
      By_id.replace pipeline.windows minute window;
      window

let sums_of window campaign =
  match By_id.find_opt window campaign with
  | Some sums -> sums
  | None ->
      let sums = no_sums () in
      By_id.replace window campaign sums;
      sums

(** Counts the pair in the window if the other half is there, else waits for it. *)
let join pipeline sums notice =
  let count_pair price_cents delay_ms =
    By_name.remove pipeline.waiting notice.bid;
    sums.pairs <- sums.pairs + 1;
    sums.paired_cents <- sums.paired_cents + price_cents;
    sums.delay_ms <- sums.delay_ms + delay_ms
  in
  match (notice, By_name.find_opt pipeline.waiting notice.bid) with
  | { detail = Win { price_cents }; at = won_at; _ }, Some { detail = Play _; at = played_at; _ }
  | { detail = Play _; at = played_at; _ }, Some { detail = Win { price_cents }; at = won_at; _ } ->
      count_pair price_cents (played_at - won_at)
  | _ ->
      By_name.replace pipeline.waiting notice.bid notice;
      Queue.add notice pipeline.waiting_by_arrival

let count pipeline notice minute =
  let sums = sums_of (window_of pipeline minute) notice.campaign in
  match notice.detail with
  | Win { price_cents } ->
      sums.wins <- sums.wins + 1;
      sums.spend_cents <- sums.spend_cents + price_cents;
      join pipeline sums notice
  | Loss { reason } -> sums.losses.(reason) <- sums.losses.(reason) + 1
  | Play { seconds } ->
      sums.plays <- sums.plays + 1;
      sums.seconds <- sums.seconds + seconds;
      join pipeline sums notice

let in_order table = List.sort (fun (a, _) (b, _) -> Int.compare a b) (List.of_seq (By_id.to_seq table))

let hash_window hash minute window =
  let add = List.iter (Hash.add hash) in
  add [ minute; By_id.length window ];
  List.iter
    (fun (campaign, { wins; spend_cents; losses; plays; seconds; pairs; paired_cents; delay_ms }) ->
      add [ campaign; wins; spend_cents ];
      Array.iter (Hash.add hash) losses;
      add [ plays; seconds; pairs; paired_cents; delay_ms ])
    (in_order window)

let close_before pipeline minute =
  if minute > pipeline.first_open then (
    pipeline.first_open <- minute;
    List.iter
      (fun (m, window) ->
        if m < minute then (
          By_id.remove pipeline.windows m;
          hash_window pipeline.hash m window))
      (in_order pipeline.windows))

let process pipeline notice =
  forget_ids pipeline (notice.arrived_at - dedupe_ms);
  give_up pipeline (notice.arrived_at - join_ms);
  if By_name.mem pipeline.known notice.id then pipeline.duplicates <- pipeline.duplicates + 1
  else (
    By_name.replace pipeline.known notice.id ();
    Queue.add notice pipeline.known_by_arrival;
    let minute = notice.at / minute_ms in
    if minute < pipeline.first_open then pipeline.late <- pipeline.late + 1
    else (
      count pipeline notice minute;
      close_before pipeline ((notice.at - pipeline.lateness) / minute_ms)))

let finish pipeline =
  close_before pipeline max_int;
  let { hash; duplicates; late; known; waiting; unplayed; orphaned; _ } = pipeline in
  List.iter (Hash.add hash) [ duplicates; late; By_name.length known; By_name.length waiting ];
  Array.iter2
    (fun unplayed orphaned ->
      Hash.add hash unplayed;
      Hash.add hash orphaned)
    unplayed orphaned;
  Hash.value hash

(* --- The stream *)

let draw_delay rng =
  let kind = Rng.below rng 100 in
  Rng.below rng (if kind < 80 then 2000 else if kind < 97 then 60_000 else 900_000)

(** Adds the notice to the stream, sometimes twice. *)
let send rng stream notice =
  let arrived_at = notice.at + draw_delay rng in
  Dynarray.add_last stream { notice with arrived_at };
  if Rng.below rng 20 = 0 then
    let longest = if Rng.below rng 10 = 0 then 1_200_000 else 60_000 in
    Dynarray.add_last stream { notice with arrived_at = arrived_at + Rng.below rng longest }

let send_bid rng stream b at =
  let u = Rng.float rng in
  let campaign = Float.to_int (u *. u *. Float.of_int campaign_count) in
  let bid = Printf.sprintf "%08x" (b * 0x9e3779b1 land 0xffffffff) in
  let send kind at detail = send rng stream { id = bid ^ "-" ^ kind; bid; campaign; at; arrived_at = 0; detail } in
  let is_played =
    if Rng.below rng 100 < 35 then (
      send "win" at (Win { price_cents = 100 + Rng.below rng 900 });
      Rng.below rng 10 <> 0)
    else (
      send "loss" at (Loss { reason = Rng.below rng reasons });
      Rng.below rng 200 = 0)
  in
  if is_played then
    let played_at = at + 1000 + Rng.below rng 240_000 in
    let seconds = [| 10; 15; 20; 30 |].(Rng.below rng 4) in
    send "play" played_at (Play { seconds })

let make_stream () =
  let rng = Rng.create 63 in
  let stream = Dynarray.create () in
  let at = ref 0 in
  for b = 0 to bids - 1 do
    at := !at + Rng.below rng 60;
    send_bid rng stream b !at
  done;
  let stream = Dynarray.to_array stream in
  (* Notices that arrive together keep their order. *)
  Array.stable_sort (fun a b -> Int.compare a.arrived_at b.arrived_at) stream;
  stream

let () =
  let stream = make_stream () in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let first = Rng.below rng (Array.length stream - notices_per_iteration) in
      let pipeline = make_pipeline (30_000 + Rng.below rng 90_000) in
      for n = first to first + notices_per_iteration - 1 do
        process pipeline stream.(n)
      done;
      finish pipeline)
