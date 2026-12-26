let block_count = 600
let block_lines = 500
let campaign_count = 400
let campaign_name n = Printf.sprintf "cmp-%03d" n

let sign ~screen ~campaign ~time ~shown_ms =
  let hash = Hash.create () in
  Hash.add_string hash screen;
  Hash.add_string hash campaign;
  Hash.add hash time;
  Hash.add hash shown_ms;
  Hash.value hash

let format_signature signature = Printf.sprintf "%08x" signature

let draw_line rng (screens : Pool.screen array) time =
  let u = Rng.float rng in
  let known = screens.(Float.to_int (u *. u *. Float.of_int (Array.length screens))).code in
  let campaign = campaign_name (Rng.below rng campaign_count) in
  let shown_ms = 1000 + Rng.below rng 14_000 in
  let status = if Rng.below rng 50 = 0 then "failed" else "ok" in
  let damage = Rng.below rng 60 in
  let screen = if damage = 2 then "SCR-999999" else known in
  let signature = sign ~screen ~campaign ~time ~shown_ms in
  let signature = if damage = 1 then signature lxor 1 else signature in
  let line = Printf.sprintf "%d|%s|%s|%d|%s|%s" time screen campaign shown_ms status (format_signature signature) in
  if damage = 0 then String.take_first (Rng.below rng (String.length line)) line else line

(** Blocks of lines, as text. *)
let make screens =
  let rng = Rng.create 3 in
  let time = ref 1_790_000_000 in
  let next_line _ =
    time := !time + Rng.below rng 6;
    draw_line rng screens !time
  in
  Array.init block_count (fun _ -> String.concat "\n" (List.init block_lines next_line))
