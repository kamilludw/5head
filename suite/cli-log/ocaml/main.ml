module String_table = Hashtbl.Make (String)

type status = Played | Failed | Skipped

type play = { hour : int; screen : string; campaign : string; shown_ms : int; load_ms : int; status : status }
type campaign_stats = { mutable plays : int; mutable shown_ms : int; screens : unit String_table.t }
type screen_stats = { mutable plays : int; mutable failed : int; mutable shown_ms : int }

type summary = {
  mutable lines : int;
  mutable unreadable : int;
  mutable ok_count : int;
  mutable failed_count : int;
  mutable skipped_count : int;
  plays_per_hour : int array;
  loads_ms : int Dynarray.t;
  screens : screen_stats String_table.t;
  campaigns : campaign_stats String_table.t;
}

(* --- Reading *)

let parse_status = function "ok" -> Some Played | "failed" -> Some Failed | "skipped" -> Some Skipped | _ -> None

(** [int_of_string_opt] alone would take [0x10], [1_000] and [-1] as well. *)
let parse_whole text = if String.for_all (fun c -> c >= '0' && c <= '9') text then int_of_string_opt text else None

let parse_play line =
  let ( let* ) = Option.bind in
  match String.split_on_char ' ' line with
  | [ time; screen; campaign; shown; load; status ] when String.length time = 24 ->
      let* hour = parse_whole (String.sub time 11 2) in
      let* shown_ms = parse_whole shown in
      let* load_ms = parse_whole load in
      let* status = parse_status status in
      if hour < 24 then Some { hour; screen; campaign; shown_ms; load_ms; status } else None
  | _ -> None

let empty_summary () =
  {
    lines = 0;
    unreadable = 0;
    ok_count = 0;
    failed_count = 0;
    skipped_count = 0;
    plays_per_hour = Array.make 24 0;
    loads_ms = Dynarray.create ();
    screens = String_table.create 1024;
    campaigns = String_table.create 64;
  }

let find_or_add table key create =
  match String_table.find_opt table key with
  | Some value -> value
  | None ->
      let value = create () in
      String_table.add table key value;
      value

let add_play summary play =
  let screen = find_or_add summary.screens play.screen (fun () -> { plays = 0; failed = 0; shown_ms = 0 }) in
  screen.plays <- screen.plays + 1;
  screen.shown_ms <- screen.shown_ms + play.shown_ms;
  (match play.status with
  | Played -> summary.ok_count <- summary.ok_count + 1
  | Failed ->
      summary.failed_count <- summary.failed_count + 1;
      screen.failed <- screen.failed + 1
  | Skipped -> summary.skipped_count <- summary.skipped_count + 1);
  summary.plays_per_hour.(play.hour) <- summary.plays_per_hour.(play.hour) + 1;
  Dynarray.add_last summary.loads_ms play.load_ms;

  let campaign =
    find_or_add summary.campaigns play.campaign (fun () -> { plays = 0; shown_ms = 0; screens = String_table.create 1024 })
  in
  campaign.plays <- campaign.plays + 1;
  campaign.shown_ms <- campaign.shown_ms + play.shown_ms;
  String_table.replace campaign.screens play.screen ()

let add_line summary line =
  if not (String.is_valid_utf_8 line) then failwith "the log is not UTF-8";
  summary.lines <- summary.lines + 1;
  match parse_play line with
  | Some play -> add_play summary play
  | None -> summary.unreadable <- summary.unreadable + 1

(* --- The report *)

let rec format_count n = if n < 1000 then string_of_int n else Printf.sprintf "%s,%03d" (format_count (n / 1000)) (n mod 1000)

let format_duration ms =
  let seconds = ms / 1000 in
  Printf.sprintf "%d:%02d:%02d" (seconds / 3600) (seconds / 60 mod 60) (seconds mod 60)

(** One decimal, rounded half up. *)
let format_percent part whole =
  let tenths = ((part * 2000) + whole) / (whole * 2) in
  Printf.sprintf "%d.%d%%" (tenths / 10) (tenths mod 10)

let format_percentiles loads_ms =
  let sorted = Dynarray.to_array loads_ms in
  Array.sort Int.compare sorted;
  let percentile p =
    let rank = ((p * Array.length sorted) + 99) / 100 in
    Printf.sprintf "p%d %d" p (if rank = 0 then 0 else sorted.(rank - 1))
  in
  String.concat ", " (List.map percentile [ 50; 90; 95; 99; 100 ])

(** The entries of a table in the order of [by], and of their names on a tie. *)
let ranked by table =
  String_table.to_seq table |> List.of_seq
  |> List.sort (fun (a_name, a) (b_name, b) -> match by a b with 0 -> String.compare a_name b_name | order -> order)

let report summary =
  let out = Buffer.create 8192 in
  let print format = Printf.bprintf out format in
  let plays = summary.lines - summary.unreadable in
  print "%s lines, %s plays, %s unreadable\n" (format_count summary.lines) (format_count plays) (format_count summary.unreadable);
  print "ok %s, failed %s, skipped %s\n" (format_count summary.ok_count) (format_count summary.failed_count)
    (format_count summary.skipped_count);
  print "load time in ms: %s\n" (format_percentiles summary.loads_ms);

  print "\nPlays per hour\n";
  let busiest = Array.fold_left Int.max 1 summary.plays_per_hour in
  Array.iteri
    (fun hour count -> print "  %02d %7s %s\n" hour (format_count count) (String.make (count * 40 / busiest) '#'))
    summary.plays_per_hour;

  let by_screen = ranked (fun a b -> Int.compare b.shown_ms a.shown_ms) summary.screens in
  let total_shown_ms = List.fold_left (fun total (_, stats) -> total + stats.shown_ms) 0 by_screen in
  print "\nTop screens of %d\n" (List.length by_screen);
  List.iter
    (fun (screen, { plays; shown_ms; _ }) ->
      let share = format_percent shown_ms total_shown_ms in
      print "  %-12s %7s plays %10s %6s\n" screen (format_count plays) (format_duration shown_ms) share)
    (List.take 10 by_screen);

  let by_campaign =
    ranked (fun (a : campaign_stats) (b : campaign_stats) -> Int.compare b.shown_ms a.shown_ms) summary.campaigns
  in
  print "\nTop campaigns of %d\n" (List.length by_campaign);
  List.iter
    (fun (campaign, { plays; shown_ms; screens }) ->
      let share = format_percent shown_ms total_shown_ms in
      print "  %-12s %7s plays %10s %6s on %d screens\n" campaign (format_count plays) (format_duration shown_ms) share
        (String_table.length screens))
    (List.take 10 by_campaign);

  let by_failures = ranked (fun a b -> Int.compare (b.failed * a.plays) (a.failed * b.plays)) summary.screens in
  print "\nLeast reliable screens\n";
  List.filter (fun (_, stats) -> stats.plays >= 100) by_failures
  |> List.take 10
  |> List.iter (fun (screen, { plays; failed; _ }) ->
         print "  %-12s %7s of %s failed, %s\n" screen (format_count failed) (format_count plays) (format_percent failed plays));
  Buffer.contents out

let fail message =
  prerr_endline message;
  exit 1

let summarise path =
  let summary = empty_summary () in
  In_channel.with_open_bin path (In_channel.fold_lines (fun () -> add_line summary) ());
  summary

let () =
  if Array.length Sys.argv < 2 then fail "usage: cli-log <file>";
  match summarise Sys.argv.(1) with
  | summary -> print_string (report summary)
  | exception (Sys_error message | Failure message) -> fail message
