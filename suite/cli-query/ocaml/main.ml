module String_set = Set.Make (String)

module Place_table = Hashtbl.Make (struct
  type t = string * string

  let equal (country, venue) (other_country, other_venue) =
    String.equal country other_country && String.equal venue other_venue

  let hash (country, venue) = (31 * String.hash country) + String.hash venue
end)

let period_from, period_to = ("2026-11-01", "2026-11-30")
let south, north, west, east = (45., 62., -5., 25.)
let min_weekly = 5000
let max_groups = 40
let top_screens = 3

type screen_result = { screen : Export.screen; bookings : int; revenue_cents : int }

type group = {
  mutable bookings : int;
  mutable impressions : int;
  mutable revenue_cents : int;
  mutable campaigns : String_set.t;
  mutable advertisers : String_set.t;
  mutable screens : screen_result list;
}

let is_wanted (s : Export.screen) =
  s.place.lat >= south && s.place.lat <= north && s.place.lon >= west && s.place.lon <= east
  && (not (List.exists (String.equal "dimmed") s.tags))
  && s.weekly_impressions >= min_weekly
  && Option.for_all (fun day -> String.compare day period_from < 0) s.closed_until

let counts (s : Export.screen) (b : Export.booking) =
  (match b.status with Confirmed | Live -> true | Draft | Cancelled -> false)
  && String.compare b.from period_to <= 0
  && String.compare b.until period_from >= 0
  && b.cpm_cents >= s.floor_cents

let find_group groups place =
  match Place_table.find_opt groups place with
  | Some group -> group
  | None ->
      let group =
        {
          bookings = 0;
          impressions = 0;
          revenue_cents = 0;
          campaigns = String_set.empty;
          advertisers = String_set.empty;
          screens = [];
        }
      in
      Place_table.add groups place group;
      group

(** Adds the booking to the group and returns its revenue. *)
let add_booking group (s : Export.screen) (b : Export.booking) =
  let impressions = Float.to_int (Float.of_int s.weekly_impressions *. b.share) in
  group.impressions <- group.impressions + impressions;
  group.campaigns <- String_set.add b.campaign group.campaigns;
  group.advertisers <- String_set.add b.advertiser group.advertisers;
  impressions * b.cpm_cents / 1000

let add_screen groups (screen : Export.screen) =
  match List.filter (counts screen) screen.bookings with
  | [] -> ()
  | booked ->
      let group = find_group groups (screen.place.country, screen.venue) in
      let revenue_cents = List.fold_left (fun sum booking -> sum + add_booking group screen booking) 0 booked in
      let bookings = List.length booked in
      group.bookings <- group.bookings + bookings;
      group.revenue_cents <- group.revenue_cents + revenue_cents;
      group.screens <- { screen; bookings; revenue_cents } :: group.screens

(* --- The report *)

let report_screen { screen; bookings; revenue_cents } =
  `Assoc
    [
      ("code", `String screen.code);
      ("name", `String screen.name);
      ("city", `String screen.place.city);
      ("size", `String (Printf.sprintf "%dx%d" screen.size.width screen.size.height));
      ("bookings", `Int bookings);
      ("revenueCents", `Int revenue_cents);
    ]

let by_revenue (a : screen_result) (b : screen_result) =
  match Int.compare b.revenue_cents a.revenue_cents with
  | 0 -> String.compare a.screen.code b.screen.code
  | order -> order

let report_group ((country, venue), group) =
  let top = List.sort by_revenue group.screens |> List.take top_screens in
  `Assoc
    [
      ("country", `String country);
      ("venue", `String venue);
      ("screens", `Int (List.length group.screens));
      ("bookings", `Int group.bookings);
      ("impressions", `Int group.impressions);
      ("revenueCents", `Int group.revenue_cents);
      ("campaigns", `Int (String_set.cardinal group.campaigns));
      ("advertisers", `List (List.map (fun name -> `String name) (String_set.elements group.advertisers)));
      ("top", `List (List.map report_screen top));
    ]

let by_revenue_and_place ((country_a, venue_a), a) ((country_b, venue_b), b) =
  match Int.compare b.revenue_cents a.revenue_cents with
  | 0 -> ( match String.compare country_a country_b with 0 -> String.compare venue_a venue_b | order -> order)
  | order -> order

let make_report (export : Export.t) =
  let groups = Place_table.create 256 in
  List.iter (add_screen groups) (List.filter is_wanted export.screens);
  let groups = Place_table.to_seq groups |> List.of_seq |> List.sort by_revenue_and_place in
  let total number = `Int (List.fold_left (fun sum (_, group) -> sum + number group) 0 groups) in
  `Assoc
    [
      ("network", `String export.network);
      ("exportedAt", `String export.exported_at);
      ("period", `Assoc [ ("from", `String period_from); ("to", `String period_to) ]);
      ("screens", total (fun group -> List.length group.screens));
      ("bookings", total (fun group -> group.bookings));
      ("revenueCents", total (fun group -> group.revenue_cents));
      ("groups", `List (List.map report_group (List.take max_groups groups)));
    ]

(** Every element on a line of its own; Yojson's own printer puts short lists on one line. *)
let rec print_json out indent (json : Yojson.Basic.t) =
  let print_all opening closing print_item items =
    let break indent = Printf.bprintf out "\n%*s" indent "" in
    Buffer.add_char out opening;
    List.iteri
      (fun i item ->
        if i > 0 then Buffer.add_char out ',';
        break (indent + 2);
        print_item item)
      items;
    break indent;
    Buffer.add_char out closing
  in
  match json with
  | `Assoc (_ :: _ as members) ->
      let print_member (key, value) =
        Printf.bprintf out "%s: " (Yojson.Basic.to_string (`String key));
        print_json out (indent + 2) value
      in
      print_all '{' '}' print_member members
  | `List (_ :: _ as items) -> print_all '[' ']' (print_json out (indent + 2)) items
  | json -> Buffer.add_string out (Yojson.Basic.to_string json)

let fail message =
  prerr_endline message;
  exit 1

let read_export path =
  let text = In_channel.with_open_bin path In_channel.input_all in
  if not (String.is_valid_utf_8 text) then failwith (path ^ " is not UTF-8");
  Export.of_json (Yojson.Basic.from_string text)

let () =
  if Array.length Sys.argv < 2 then fail "usage: cli-query <file>";
  match read_export Sys.argv.(1) with
  | export ->
      let out = Buffer.create 65_536 in
      print_json out 0 (make_report export);
      print_endline (Buffer.contents out)
  | exception (Sys_error message | Failure message | Yojson.Json_error message) -> fail message
