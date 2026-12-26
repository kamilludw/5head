module String_map = Map.Make (String)
module String_set = Set.Make (String)

let currencies = [ "DKK"; "EUR"; "GBP"; "NOK"; "PLN"; "SEK" ]
let known_countries = [ "BE"; "DK"; "ES"; "FI"; "GB"; "IE"; "NL"; "NO"; "PL"; "SE" ]
let known_venues =
  [ "airport"; "bus_shelter"; "cinema"; "gym"; "mall"; "metro"; "office"; "pub"; "rail"; "retail"; "street"; "supermarket" ]

let campaign_properties =
  [
    "id";
    "advertiser";
    "start";
    "end";
    "budgetCents";
    "dailyCapCents";
    "maxCpmCents";
    "countries";
    "venues";
    "hours";
    "creatives";
  ]

type finding = { path : string; message : string }

type campaign = {
  id : string option;
  days : int option;
  budget_cents : int option;
  countries : string list;
  creatives : string list;
  is_valid : bool;
}

let ( let* ) = Option.bind
let mem name names = List.exists (String.equal name) names

(* --- Reading generic JSON: a value that is missing or wrong is reported and comes back as [None] *)

type findings = { mutable errors : finding list; mutable warnings : finding list }

let error findings path format =
  let add message =
    findings.errors <- { path; message } :: findings.errors;
    None
  in
  Printf.ksprintf add format

let warn findings path format =
  Printf.ksprintf (fun message -> findings.warnings <- { path; message } :: findings.warnings) format

let read_object findings value ~path ~properties =
  match value with
  | Some (`Assoc members) ->
      let members = String_map.of_list members in
      String_map.iter
        (fun key _ -> if not (mem key properties) then warn findings (path ^ "." ^ key) "is not a known property")
        members;
      Some members
  | _ -> error findings path "must be an object"

let read_integer findings parent key ~path ~min ~max =
  let path = path ^ "." ^ key in
  let within number =
    if number < Float.of_int min || number > Float.of_int max then
      error findings path "must be from %d to %d, not %Ld" min max (Int64.of_float number)
    else Some (Float.to_int number)
  in
  match String_map.find_opt key parent with
  | None -> error findings path "is missing"
  | Some (`Int number) -> within (Float.of_int number)
  | Some (`Intlit number) -> within (Float.of_string number)
  | Some (`Float number) when Float.is_integer number -> within number
  | Some _ -> error findings path "must be a whole number"

let read_text findings parent key ~path =
  let path = path ^ "." ^ key in
  match String_map.find_opt key parent with
  | None -> error findings path "is missing"
  | Some (`String text) when not (String.is_empty text) -> Some text
  | Some _ -> error findings path "must be a text that is not empty"

let is_digit c = c >= '0' && c <= '9'
let is_id_char c = (c >= 'a' && c <= 'z') || is_digit c || c = '-'

(** An id that is not in [taken] yet; it is added. *)
let read_id findings parent ~path ~taken =
  let* id = read_text findings parent "id" ~path in
  let path = path ^ ".id" in
  if not (String.for_all is_id_char id) then error findings path "may only have a-z, 0-9 and hyphens"
  else begin
    if Hashtbl.mem taken id then ignore (error findings path "\"%s\" is taken" id);
    Hashtbl.replace taken id ();
    Some id
  end

let days_in_month year month =
  match month with
  | 2 when (year mod 4 = 0 && year mod 100 <> 0) || year mod 400 = 0 -> 29
  | 2 -> 28
  | 4 | 6 | 9 | 11 -> 30
  | _ -> 31

(** Days since 0000-01-01, if [text] is a real date written as YYYY-MM-DD. *)
let parse_date text =
  match String.split_on_char '-' text with
  | [ year; month; day ] as parts
    when String.length year = 4
         && String.length month = 2
         && String.length day = 2
         && List.for_all (String.for_all is_digit) parts ->
      let year = int_of_string year and month = int_of_string month and day = int_of_string day in
      if month < 1 || month > 12 || day < 1 || day > days_in_month year month then None
      else
        let leap_days = ((year + 3) / 4) - ((year + 99) / 100) + ((year + 399) / 400) in
        let months = List.init (month - 1) (fun m -> days_in_month year (m + 1)) in
        Some ((year * 365) + leap_days + List.fold_left ( + ) (day - 1) months)
  | _ -> None

let read_date findings parent key ~path =
  let* text = read_text findings parent key ~path in
  match parse_date text with None -> error findings (path ^ "." ^ key) "\"%s\" is not a date" text | days -> days

(** Empty if there is no such list. *)
let read_list findings parent key ~path =
  let path = path ^ "." ^ key in
  let list =
    match String_map.find_opt key parent with
    | Some (`List (_ :: _ as list)) -> Some list
    | Some _ -> error findings path "must be a list that is not empty"
    | None -> error findings path "is missing"
  in
  Option.value list ~default:[]

(** The entries of a list that [is_known] accepts, without repeats. *)
let read_names findings parent key ~path ~is_known =
  let add (i, names) value =
    let path = Printf.sprintf "%s.%s[%d]" path key i in
    let name =
      match value with
      | `String name when not (is_known name) -> error findings path "\"%s\" is unknown" name
      | `String name when mem name names -> error findings path "\"%s\" is there twice" name
      | `String name -> Some name
      | _ -> error findings path "must be a text"
    in
    (i + 1, Option.to_list name @ names)
  in
  let _, names = List.fold_left add (0, []) (read_list findings parent key ~path) in
  List.rev names

(* --- The config *)

let format_cents cents =
  let rec group n = if n < 1000 then string_of_int n else Printf.sprintf "%s,%03d" (group (n / 1000)) (n mod 1000) in
  Printf.sprintf "%s.%02d" (group (cents / 100)) (cents mod 100)

let read_creative findings value ~path ~taken =
  let* creative = read_object findings (Some value) ~path ~properties:[ "id"; "width"; "height"; "seconds" ] in
  let id = read_id findings creative ~path ~taken in
  ignore (read_integer findings creative "width" ~path ~min:1 ~max:7680);
  ignore (read_integer findings creative "height" ~path ~min:1 ~max:7680);
  ignore (read_integer findings creative "seconds" ~path ~min:5 ~max:60);
  id

let read_days findings campaign ~path =
  let first = read_date findings campaign "start" ~path in
  let last = read_date findings campaign "end" ~path in
  match (first, last) with
  | Some first, Some last when last < first -> error findings (path ^ ".end") "is before the start"
  | Some first, Some last -> Some (last - first + 1)
  | _ -> None

let read_hours findings campaign ~path =
  let path = path ^ ".hours" in
  let hours = read_object findings (String_map.find_opt "hours" campaign) ~path ~properties:[ "from"; "to" ] in
  Option.iter
    (fun hours ->
      let from = read_integer findings hours "from" ~path ~min:0 ~max:23 in
      ignore (read_integer findings hours "to" ~path ~min:(Option.value from ~default:0 + 1) ~max:24))
    hours

let read_campaign findings value ~path ~taken ~creative_ids =
  let errors_before = List.length findings.errors in
  match read_object findings (Some value) ~path ~properties:campaign_properties with
  | None -> { id = None; days = None; budget_cents = None; countries = []; creatives = []; is_valid = false }
  | Some campaign ->
      let id = read_id findings campaign ~path ~taken in
      ignore (read_text findings campaign "advertiser" ~path);
      let days = read_days findings campaign ~path in
      let budget_cents = read_integer findings campaign "budgetCents" ~path ~min:1 ~max:1_000_000_000 in
      let highest_cap = Option.value budget_cents ~default:1_000_000_000 in
      let daily_cap_cents = read_integer findings campaign "dailyCapCents" ~path ~min:1 ~max:highest_cap in
      (match (budget_cents, daily_cap_cents, days) with
      | Some budget, Some daily_cap, Some days when daily_cap * days < budget ->
          let spendable = format_cents (daily_cap * days) in
          warn findings (path ^ ".dailyCapCents") "allows only %s of %s to be spent" spendable (format_cents budget)
      | _ -> ());
      ignore (read_integer findings campaign "maxCpmCents" ~path ~min:50 ~max:10_000);
      let countries = read_names findings campaign "countries" ~path ~is_known:(fun name -> mem name known_countries) in
      ignore (read_names findings campaign "venues" ~path ~is_known:(fun name -> mem name known_venues));
      read_hours findings campaign ~path;
      let creatives = read_names findings campaign "creatives" ~path ~is_known:(Hashtbl.mem creative_ids) in
      { id; days; budget_cents; countries; creatives; is_valid = List.length findings.errors = errors_before }

(* --- The report *)

(** Fills up to [width] characters; [%-32s] would count bytes. *)
let pad width text =
  let length = String.fold_left (fun length c -> if Char.code c land 0xc0 = 0x80 then length else length + 1) 0 text in
  text ^ String.make (Int.max 0 (width - length)) ' '

let format_findings title findings =
  let lines = List.map (fun { path; message } -> Printf.sprintf "  %s %s\n" (pad 32 path) message) findings in
  Printf.sprintf "%s (%d)\n%s\n" title (List.length findings) (String.concat "" (List.sort String.compare lines))

let format_campaign campaign =
  let id = Option.value campaign.id ~default:"-" in
  let days = Option.fold campaign.days ~none:"-" ~some:string_of_int in
  let budget = Option.fold campaign.budget_cents ~none:"-" ~some:format_cents in
  let status = if campaign.is_valid then "ok" else "has errors" in
  Printf.sprintf "  %-24s %4s %14s  %-10s  %s\n" id days budget status (String.concat " " campaign.countries)

let validate config =
  let findings = { errors = []; warnings = [] } in
  let path = "config" in
  let root = read_object findings (Some config) ~path ~properties:[ "version"; "currency"; "creatives"; "campaigns" ] in
  let root = Option.value root ~default:String_map.empty in
  ignore (read_integer findings root "version" ~path ~min:1 ~max:1);
  let currency = read_text findings root "currency" ~path in
  Option.iter
    (fun currency -> if not (mem currency currencies) then ignore (error findings "config.currency" "\"%s\" is unknown" currency))
    currency;

  let creative_ids = Hashtbl.create 64 in
  let creatives =
    read_list findings root "creatives" ~path
    |> List.mapi (fun i value -> read_creative findings value ~path:(Printf.sprintf "creatives[%d]" i) ~taken:creative_ids)
  in
  let campaign_ids = Hashtbl.create 64 in
  let campaigns =
    read_list findings root "campaigns" ~path
    |> List.mapi (fun i value ->
           read_campaign findings value ~path:(Printf.sprintf "campaigns[%d]" i) ~taken:campaign_ids ~creative_ids)
  in
  let used = String_set.of_list (List.concat_map (fun campaign -> campaign.creatives) campaigns) in
  List.iteri
    (fun i -> function
      | Some id when not (String_set.mem id used) -> warn findings (Printf.sprintf "creatives[%d]" i) "\"%s\" is not used" id
      | _ -> ())
    creatives;

  let valid = List.filter (fun campaign -> campaign.is_valid) campaigns in
  let total = List.fold_left (fun total campaign -> total + Option.value campaign.budget_cents ~default:0) 0 valid in
  String.concat ""
    [
      Printf.sprintf "%d creatives, %d campaigns\n\n" (List.length creatives) (List.length campaigns);
      format_findings "Errors" findings.errors;
      format_findings "Warnings" findings.warnings;
      Printf.sprintf "Campaigns\n  %-24s days %14s  %-10s  countries\n" "id" "budget" "status";
      String.concat "" (List.map format_campaign campaigns);
      Printf.sprintf "\n%d of %d campaigns are ok, with a budget of %s %s\n" (List.length valid) (List.length campaigns)
        (format_cents total)
        (Option.value currency ~default:"");
    ]

let fail message =
  prerr_endline message;
  exit 1

let read_file path =
  let text = In_channel.with_open_bin path In_channel.input_all in
  if String.is_valid_utf_8 text then text else failwith (path ^ " is not UTF-8")

let () =
  if Array.length Sys.argv < 2 then fail "usage: cli-validate <file>";
  match Yojson.Safe.from_string (read_file Sys.argv.(1)) with
  | config -> print_string (validate config)
  | exception (Sys_error message | Failure message | Yojson.Json_error message) -> fail message
