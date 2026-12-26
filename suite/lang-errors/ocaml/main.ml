let line_count = 100_000
let lines_per_round = 80_000
let logged_errors = 20
let unknown_venues = [| "kiosk"; "library"; "museum"; "harbour" |]
let fields = 6
let kinds = 4

(* --- The lines *)

let format_degrees degrees =
  let scaled = Float.to_int (Float.floor ((degrees *. 10_000.) +. 0.5)) in
  let sign = if scaled < 0 then "-" else "" in
  Printf.sprintf "%s%d.%04d" sign (Int.abs scaled / 10_000) (Int.abs scaled mod 10_000)

(** One of eleven kinds of damage. *)
let damage rng (screen : Pool.screen) fields ~opens ~closes ~longitude =
  let replace field text = List.mapi (fun n old -> if n = Record.field_number field then text else old) fields in
  match Rng.below rng 11 with
  | 0 -> List.take (1 + Rng.below rng 5) fields
  | 1 ->
      let emptied = Rng.below rng 6 in
      List.mapi (fun n old -> if n = emptied then "" else old) fields
  | 2 | 3 | 4 ->
      let broken = Rng.below rng 6 in
      let at = Rng.below rng (String.length (List.nth fields broken)) in
      let break = String.mapi (fun n c -> if n = at then '#' else c) in
      List.mapi (fun n old -> if n = broken then break old else old) fields
  | 5 -> replace Size (Printf.sprintf "%dx%d" (20_000 + Rng.below rng 10_000) screen.height)
  | 6 -> replace Hours (Printf.sprintf "%d:00-%s" (25 + Rng.below rng 75) closes)
  | 7 -> replace Hours (opens ^ "-00:00")
  | 8 ->
      let whole = 90 + Rng.below rng 10 in
      let fraction = 1 + Rng.below rng 9999 in
      replace Position (Printf.sprintf "%d.%04d,%s" whole fraction longitude)
  | 9 -> replace Venue unknown_venues.(Rng.below rng 4)
  | _ -> replace Floor "0.00"

let write_line rng (screen : Pool.screen) =
  let opens = Printf.sprintf "%02d:%02d" screen.open_hour (15 * Rng.below rng 4) in
  let closes = Printf.sprintf "%02d:00" screen.close_hour in
  let longitude = format_degrees screen.lon in
  let fields =
    [
      screen.code;
      Printf.sprintf "%dx%d" screen.width screen.height;
      opens ^ "-" ^ closes;
      Printf.sprintf "%d.%02d" (screen.floor_cents / 100) (screen.floor_cents mod 100);
      format_degrees screen.lat ^ "," ^ longitude;
      screen.venue;
    ]
  in
  let is_damaged = Rng.below rng 10 < 3 in
  String.concat ";" (if is_damaged then damage rng screen fields ~opens ~closes ~longitude else fields)

(* --- The hash *)

let hash_record hash ({ id; size; hours; floor_cents; position; venue } : Record.t) =
  List.iter (Hash.add hash)
    [ id; size.width; size.height; hours.opens; hours.closes; floor_cents; position.latitude; position.longitude; venue ]

(** Hashes what the error carries and returns the number of its kind. *)
let hash_cause hash : Record.error -> int = function
  | Missing ->
      Hash.add hash 0;
      0
  | Malformed text ->
      Hash.add hash 1;
      Hash.add_string hash text;
      1
  | Out_of_range { value; _ } ->
      Hash.add hash 2;
      Hash.add hash value;
      2
  | Unknown text ->
      Hash.add hash 3;
      Hash.add_string hash text;
      3

let () =
  let setup = Rng.create 10 in
  let lines = Array.map (write_line setup) (Pool.make line_count 9) in
  Bench.run (fun i ->
      let start = Rng.below (Rng.create i) line_count in
      let hash = Hash.create () in
      let counts = Array.make_matrix kinds fields 0 in
      let logged = ref 0 in
      for n = 0 to lines_per_round - 1 do
        match Record.parse lines.((start + n) mod line_count) with
        | Ok record -> hash_record hash record
        | Error error ->
            let kind = hash_cause hash error.cause in
            let field = Record.field_number error.field in
            Hash.add hash field;
            counts.(kind).(field) <- counts.(kind).(field) + 1;
            if !logged < logged_errors then begin
              Hash.add_string hash (Printf.sprintf "line %d: %s" n (Record.format_error error));
              incr logged
            end
      done;
      Array.iter (Array.iter (Hash.add hash)) counts;
      Hash.value hash)
