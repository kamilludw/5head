module By_name = Hashtbl.Make (String)
module By_id = Hashtbl.Make (Int)

let device_count = 2000
let campaign_count = 60
let requests = 100_000
let hour = 3600
let day = 86_400
let sweep_seconds = 7200

(** When one campaign was shown to one device within the last day: a ring buffer, oldest first. *)
module Servings = struct
  type t = { mutable times : int array; mutable first : int; mutable length : int }

  let create () = { times = Array.make 4 0; first = 0; length = 0 }
  let length servings = servings.length

  (** The [n]-th oldest. *)
  let get { times; first; _ } n = times.((first + n) mod Array.length times)

  let add servings time =
    let size = Array.length servings.times in
    if servings.length = size then (
      servings.times <- Array.init (2 * size) (fun n -> if n < size then get servings n else 0);
      servings.first <- 0);
    servings.times.((servings.first + servings.length) mod Array.length servings.times) <- time;
    servings.length <- servings.length + 1

  (** Forgets what is older than a day and returns how many that were. *)
  let expire servings now =
    let rec go dropped =
      if servings.length > 0 && get servings 0 <= now - day then (
        servings.first <- (servings.first + 1) mod Array.length servings.times;
        servings.length <- servings.length - 1;
        go (dropped + 1))
      else dropped
    in
    go 0

  let count_last_hour servings now =
    let rec go count =
      if count < servings.length && get servings (servings.length - 1 - count) > now - hour then go (count + 1) else count
    in
    go 0
end

type campaign = {
  per_hour : int;
  per_day : int;
  mutable served : int;
  mutable refused_by_hour : int;
  mutable refused_by_day : int;
}

let draw_campaign rng =
  let per_hour = 1 + Rng.below rng 3 in
  let per_day = per_hour + Rng.below rng 6 in
  { per_hour; per_day; served = 0; refused_by_hour = 0; refused_by_day = 0 }

type verdict = Free | Hour | Day

(* The caps are a table from device to a table from campaign to its servings. *)

let find_or_add_device devices device =
  match By_name.find_opt devices device with
  | Some campaigns -> campaigns
  | None ->
      let campaigns = By_id.create 16 in
      By_name.replace devices device campaigns;
      campaigns

let find_or_add_servings campaigns id =
  match By_id.find_opt campaigns id with
  | Some servings -> servings
  | None ->
      let servings = Servings.create () in
      By_id.replace campaigns id servings;
      servings

let check devices device id campaign now =
  match Option.bind (By_name.find_opt devices device) (fun campaigns -> By_id.find_opt campaigns id) with
  | None -> Free
  | Some servings ->
      ignore (Servings.expire servings now);
      if Servings.length servings >= campaign.per_day then Day
      else if Servings.count_last_hour servings now >= campaign.per_hour then Hour
      else Free

type swept = { dropped : int; entries : int }

let sweep devices now =
  let dropped = ref 0 in
  let entries = ref 0 in
  let sweep_servings _ servings =
    dropped := !dropped + Servings.expire servings now;
    if Servings.length servings = 0 then None else Some servings
  in
  let sweep_device _ campaigns =
    By_id.filter_map_inplace sweep_servings campaigns;
    entries := !entries + By_id.length campaigns;
    if By_id.length campaigns = 0 then None else Some campaigns
  in
  By_name.filter_map_inplace sweep_device devices;
  { dropped = !dropped; entries = !entries }

(** Serves the first candidate that is under its caps. *)
let rec serve devices campaigns device now = function
  | [] -> None
  | id :: rest -> (
      let campaign = campaigns.(id) in
      match check devices device id campaign now with
      | Free ->
          Servings.add (find_or_add_servings (find_or_add_device devices device) id) now;
          campaign.served <- campaign.served + 1;
          Some id
      | Hour ->
          campaign.refused_by_hour <- campaign.refused_by_hour + 1;
          serve devices campaigns device now rest
      | Day ->
          campaign.refused_by_day <- campaign.refused_by_day + 1;
          serve devices campaigns device now rest)

(** An index below [n]; low ones are more likely. *)
let draw_skewed rng n =
  let u = Rng.float rng in
  Float.to_int (u *. u *. Float.of_int n)

let draw_device rng =
  let high = Rng.next rng in
  let low = Rng.next rng in
  Printf.sprintf "%08x%08x" high low

let () =
  let device_rng = Rng.create 31 in
  let device_ids = Array.init device_count (fun _ -> draw_device device_rng) in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let campaigns = Array.init campaign_count (fun _ -> draw_campaign rng) in
      let devices = By_name.create 1024 in
      let hash = Hash.create () in
      let now = ref 0 in
      let next_sweep = ref sweep_seconds in
      for _ = 1 to requests do
        now := !now + Rng.below rng 5;
        let device = device_ids.(draw_skewed rng device_count) in
        let count = 2 + Rng.below rng 5 in
        let candidates = List.init count (fun _ -> draw_skewed rng campaign_count) in
        if !now >= !next_sweep then (
          let { dropped; entries } = sweep devices !now in
          List.iter (Hash.add hash) [ dropped; By_name.length devices; entries ];
          next_sweep := !next_sweep + sweep_seconds);
        Hash.add hash (Option.value (serve devices campaigns device !now candidates) ~default:0xffffffff)
      done;
      Array.iter
        (fun { served; refused_by_hour; refused_by_day; _ } ->
          List.iter (Hash.add hash) [ served; refused_by_hour; refused_by_day ])
        campaigns;
      Hash.value hash)
