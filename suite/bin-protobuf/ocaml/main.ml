let request_count = 2048
let per_iteration = 16_000
let now_us = 1_798_000_000_000_000
let places = [| ""; "Main hall"; "Café am Bahnhof"; "Østre gate"; "駅前 2番"; "Rooftop 🌇 west" |]

(* --- The requests *)

(** [below limit] of them, or [least] more. *)
let draw_list rng ?(least = 0) limit draw =
  let count = least + Rng.below rng limit in
  List.init count draw

let floor_scaled x scale = Float.to_int (Float.floor (x *. scale))

let draw_deal rng : Request.deal =
  let id = Printf.sprintf "deal-%d" (Rng.below rng 100_000) in
  let price = Float.of_int (Rng.below rng 5000) /. 100. in
  let balance_micros = floor_scaled (Rng.float rng -. 0.5) (Float.of_int (1 lsl 50)) in
  { id; price; balance_micros }

let draw_spot rng id : Request.spot =
  let floor = Float.of_int (Rng.below rng 2000) /. 100. in
  let above_one = Rng.float rng *. 40. in
  let durations_ms = draw_list rng ~least:1 4 (fun _ -> 1000 * (5 + Rng.below rng 26)) in
  let deals = draw_list rng 4 (fun _ -> draw_deal rng) in
  { id; floor; impressions = 1. +. above_one; durations_ms; deals }

let draw_request rng (screen : Pool.screen) : Request.t =
  let first = Rng.next rng in
  let second = Rng.next rng in
  let test = Rng.below rng 10 = 0 in
  let place = places.(Rng.below rng (Array.length places)) in
  let token = Bytes.init 16 (fun _ -> Char.chr (Rng.below rng 256)) in
  let spots = draw_list rng ~least:1 3 (fun n -> draw_spot rng (n + 1)) in
  let blocked_categories = draw_list rng 20 (fun _ -> Rng.below rng 1000) in
  let blocked_domains = draw_list rng 6 (fun _ -> Printf.sprintf "brand%d.example" (Rng.below rng 500)) in
  {
    id = Printf.sprintf "%08x-%08x" first second;
    received_us = 0;
    test;
    screen =
      {
        code = screen.code;
        place;
        lat_micro = floor_scaled screen.lat 1_000_000.;
        lon_micro = floor_scaled screen.lon 1_000_000.;
        width = screen.width;
        height = screen.height;
        token;
      };
    spots;
    blocked_categories;
    blocked_domains;
  }

let draw_trace rng : Request.trace =
  let session = floor_scaled (Rng.float rng) (Float.of_int (1 lsl 52)) in
  let shard = Rng.below rng 64 in
  { session; shard; origin = Printf.sprintf "edge-%d" (Rng.below rng 40) }

(* --- The hash *)

let hash_list hash hash_item items =
  Hash.add hash (List.length items);
  List.iter hash_item items

let hash_deal hash ~with_text (deal : Request.deal) =
  Hash.add_float hash deal.price;
  Hash.add_float hash (Float.of_int deal.balance_micros);
  if with_text then Hash.add_string hash deal.id

let hash_spot hash ~with_text (spot : Request.spot) =
  Hash.add hash spot.id;
  Hash.add_float hash spot.floor;
  Hash.add_float hash spot.impressions;
  hash_list hash (Hash.add hash) spot.durations_ms;
  hash_list hash (hash_deal hash ~with_text) spot.deals

let hash_request hash ~with_text (request : Request.t) =
  let screen = request.screen in
  Hash.add_float hash (Float.of_int request.received_us);
  Hash.add hash (Bool.to_int request.test);
  List.iter (Hash.add hash) [ screen.lat_micro; screen.lon_micro; screen.width; screen.height ];
  hash_list hash (hash_spot hash ~with_text) request.spots;
  hash_list hash (Hash.add hash) request.blocked_categories;
  Hash.add hash (List.length request.blocked_domains);
  if with_text then begin
    List.iter (Hash.add_string hash) (request.id :: screen.code :: screen.place :: request.blocked_domains);
    Hash.add_bytes hash screen.token
  end

let fault_number : Wire.fault -> int = function
  | Truncated -> 1
  | Bad_varint -> 2
  | Bad_tag -> 3
  | Bad_text -> 4
  | Bad_double -> 5

let () =
  let setup = Rng.create 1 in
  let inputs =
    Array.map
      (fun screen ->
        let request = draw_request setup screen in
        (request, draw_trace setup))
      (Pool.make request_count 1)
  in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let start = Rng.below rng request_count in
      let hash = Hash.create () in
      for k = 0 to per_iteration - 1 do
        let request, trace = inputs.((start + k) mod request_count) in
        request.received_us <- now_us + (60_000_000 * i) + (1000 * k);
        let { bytes; size } : Wire.Writer.t = Request.encode request trace in
        Hash.add hash size;
        if k mod 32 = 31 then begin
          let at = Rng.below rng size in
          Bytes.set_uint8 bytes at (Rng.below rng 256)
        end;
        match Request.decode bytes size with
        | decoded ->
            Hash.add hash 0;
            hash_request hash ~with_text:(i mod 8 = 7) decoded
        | exception Wire.Fault fault -> Hash.add hash (fault_number fault)
      done;
      Hash.value hash)
