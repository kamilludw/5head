module Table = Hashtbl.Make (String)

(* --- Parsing *)

type row = { line : int; cells : string list; malformed : bool }

type state =
  | Start  (** only spaces so far *)
  | Bare
  | Quoted
  | Closed of int  (** behind the quote at this position *)

type reader = {
  text : string;
  mutable pos : int;
  mutable line : int;
  unescaped : Buffer.t;  (** what the current cell has before its last doubled quote *)
}

let is_padding = function ' ' | '\t' | '\r' -> true | _ -> false

let end_cell { text; unescaped; _ } state from pos =
  let until = match state with Closed at -> at | Start | Bare | Quoted -> pos in
  if Buffer.length unescaped = 0 then String.sub text from (until - from)
  else (
    Buffer.add_substring unescaped text from (until - from);
    let cell = Buffer.contents unescaped in
    Buffer.clear unescaped;
    cell)

let read_row reader =
  let line = reader.line in
  let end_row next cells malformed =
    reader.pos <- next;
    { line; cells = List.rev cells; malformed }
  in
  let rec go pos state from cells malformed =
    if pos = String.length reader.text then
      let is_open = match state with Quoted -> true | Start | Bare | Closed _ -> false in
      end_row pos (end_cell reader state from pos :: cells) (malformed || is_open)
    else
      let c = reader.text.[pos] in
      let next = pos + 1 in
      if c = '\n' then reader.line <- reader.line + 1;
      match (state, c) with
      | Quoted, '"' -> go next (Closed pos) from cells malformed
      | Quoted, _ -> go next state from cells malformed
      | _, ',' -> go next Start next (end_cell reader state from pos :: cells) malformed
      | _, '\n' -> end_row next (end_cell reader state from pos :: cells) malformed
      | Start, '"' -> go next Quoted next cells malformed
      | Start, _ when not (is_padding c) -> go next Bare from cells malformed
      | Closed at, '"' when at = pos - 1 ->
          Buffer.add_substring reader.unescaped reader.text from (pos - from);
          go next Quoted next cells malformed
      | Closed _, _ when not (is_padding c) -> go next state from cells true
      | _ -> go next state from cells malformed
  in
  go reader.pos Start reader.pos [] false

let is_blank row = match row.cells with [ cell ] -> String.is_empty (String.trim cell) | _ -> false

(** The rows from a position on, without the blank ones. *)
let rows text pos =
  let reader = { text; pos; line = 1; unescaped = Buffer.create 64 } in
  Seq.of_dispenser (fun () -> if reader.pos < String.length text then Some (read_row reader) else None)
  |> Seq.filter (fun row -> not (is_blank row))

(* --- Validation *)

type column = Code | Name | Country | City | Lat | Lon | Venue | Size | Floor | Impressions | Hours | Tags

type frame = {
  code : string;
  name : string;
  country : string;
  city : string;
  lat : float;
  lon : float;
  venue : string;
  width : int;
  height : int;
  floor_cents : int;
  weekly_impressions : int;
  open_hour : int;
  close_hour : int;
  tags : string list;
}

type row_error =
  | Columns of { line : int; found : int }
  | Malformed of { line : int }
  | Missing of { line : int; column : column }
  | Invalid of { line : int; column : column; text : string }
  | Duplicate of { line : int; code : string; first_line : int }

let set_of words =
  let set = Table.create 64 in
  Array.iter (fun word -> Table.replace set word ()) words;
  set

let country_set = set_of Pool.countries
let venue_set = set_of Pool.venues
let tag_set = set_of Pool.tags

(* A parse function gets a trimmed cell that isn't empty. *)

let one_of known word = if Table.mem known word then Some word else None
let is_digit = function '0' .. '9' -> true | _ -> false

let parse_code cell =
  let code = String.uppercase_ascii cell in
  let digits = String.drop_first 4 code in
  if String.starts_with ~prefix:"SCR-" code && String.length digits = 6 && String.for_all is_digit digits then Some code else None

let parse_text cell =
  let spaced = String.map (function '\t' | '\n' | '\r' -> ' ' | c -> c) cell in
  Some (String.concat " " (String.split_all ~sep:" " ~drop:String.is_empty spaced))

let parse_country cell = one_of country_set (match String.uppercase_ascii cell with "UK" -> "GB" | country -> country)
let parse_venue cell = one_of venue_set (String.map (function ' ' | '-' -> '_' | c -> Char.lowercase_ascii c) cell)

let parse_decimal cell =
  let count is_counted = String.fold_left (fun n c -> if is_counted c then n + 1 else n) 0 in
  let text = String.map (function ',' -> '.' | c -> c) cell in
  let unsigned = if String.starts_with ~prefix:"-" text then String.drop_first 1 text else text in
  let digits = count is_digit unsigned in
  let points = count (Char.equal '.') unsigned in
  if digits = 0 || points > 1 || digits + points <> String.length unsigned then None else float_of_string_opt text

let parse_degrees limit cell =
  match parse_decimal cell with Some degrees as found when Float.abs degrees <= limit -> found | _ -> None

let parse_cents cell =
  match parse_decimal cell with
  | Some amount when amount > 0. ->
      let cents = amount *. 100. in
      Some (Float.to_int (Float.floor (cents +. 0.5)))
  | _ -> None

let parse_count cell =
  let rec go i digits count =
    if i = String.length cell then if digits > 0 then Some count else None
    else
      match cell.[i] with
      | '0' .. '9' when digits = 9 -> None
      | '0' .. '9' as c -> go (i + 1) (digits + 1) ((count * 10) + Char.code c - Char.code '0')
      | ' ' | ',' | '\'' -> go (i + 1) digits count
      | _ -> None
  in
  go 0 0 0

let parse_size cell =
  match String.split_on_char 'x' (String.lowercase_ascii cell) with
  | [ width; height ] -> Option.product (parse_count width) (parse_count height)
  | _ -> None

let parse_hour text = parse_count (if String.ends_with ~suffix:":00" text then String.drop_last 3 text else text)

let parse_hours = function
  | "24h" -> Some (0, 24)
  | cell -> (
      match List.map parse_hour (String.split_on_char '-' cell) with
      | [ Some opens; Some closes ] when opens < closes && closes <= 24 -> Some (opens, closes)
      | _ -> None)

let parse_tags cell =
  let tags =
    String.split_on_char '|' cell
    |> List.map (fun part -> String.lowercase_ascii (String.trim part))
    |> List.filter (fun tag -> not (String.is_empty tag))
  in
  if List.for_all (Table.mem tag_set) tags then Some (List.sort_uniq String.compare tags) else None

(** [None] if the row is faulty; then [errors] has the reasons. *)
let normalise errors ({ line; cells; malformed } : row) =
  let report error = Dynarray.add_last errors error in
  let check column parse cell =
    let text = String.trim cell in
    if String.is_empty text then (
      report (Missing { line; column });
      None)
    else
      let value = parse text in
      if Option.is_none value then report (Invalid { line; column; text });
      value
  in
  match cells with
  | _ when malformed ->
      report (Malformed { line });
      None
  | [ code; name; country; city; lat; lon; venue; size; floor; impressions; hours; tags ] -> (
      let code = check Code parse_code code in
      let name = check Name parse_text name in
      let country = check Country parse_country country in
      let city = check City parse_text city in
      let lat = check Lat (parse_degrees 90.) lat in
      let lon = check Lon (parse_degrees 180.) lon in
      let venue = check Venue parse_venue venue in
      let size = check Size parse_size size in
      let floor = check Floor parse_cents floor in
      let impressions = check Impressions parse_count impressions in
      let hours = check Hours parse_hours hours in
      let tags = if String.is_empty (String.trim tags) then Some [] else check Tags parse_tags tags in
      match (code, name, country, city, lat, lon, venue, size, floor, impressions, hours, tags) with
      | ( Some code,
          Some name,
          Some country,
          Some city,
          Some lat,
          Some lon,
          Some venue,
          Some (width, height),
          Some floor_cents,
          Some weekly_impressions,
          Some (open_hour, close_hour),
          Some tags ) ->
          Some
            {
              code;
              name;
              country;
              city;
              lat;
              lon;
              venue;
              width;
              height;
              floor_cents;
              weekly_impressions;
              open_hour;
              close_hour;
              tags;
            }
      | _ -> None)
  | _ ->
      report (Columns { line; found = List.length cells });
      None

let ingest text pos =
  let frames = Dynarray.create () in
  let errors = Dynarray.create () in
  let line_of = Table.create 1024 in
  let add line frame =
    match Table.find_opt line_of frame.code with
    | Some first_line -> Dynarray.add_last errors (Duplicate { line; code = frame.code; first_line })
    | None ->
        Table.replace line_of frame.code line;
        Dynarray.add_last frames frame
  in
  Seq.iter (fun (row : row) -> Option.iter (add row.line) (normalise errors row)) (rows text pos);
  (frames, errors)

(* --- The feed *)

let pick rng options = options.(Rng.below rng (Array.length options))

(** [units] as a decimal number with that many places. *)
let decimal places point units =
  let sign = if units < 0 then "-" else "" in
  let whole, fraction = String.cut_last places (Printf.sprintf "%0*d" (places + 1) (Int.abs units)) in
  sign ^ whole ^ point ^ fraction

let micro_degrees point degrees =
  let units = degrees *. 1e6 in
  decimal 6 point (Float.to_int (Float.floor (units +. 0.5)))

let thousands separator n = if n < 1000 then string_of_int n else Printf.sprintf "%d%s%03d" (n / 1000) separator (n mod 1000)

let messy_name (s : Pool.screen) = function
  | 0 | 1 -> Printf.sprintf "%s, \"The %s\" side" s.name s.city
  | 2 -> s.name ^ "   rear"
  | 3 -> s.name ^ "\nLevel 2"
  | _ -> s.name

let messy_venue venue = function
  | 0 -> String.uppercase_ascii venue
  | 1 -> String.replace_all ~sub:"_" ~by:" " venue
  | 2 -> String.replace_all ~sub:"_" ~by:"-" venue
  | _ -> venue

let messy_hours (s : Pool.screen) ~short =
  if not short then Printf.sprintf "%02d:00-%d:00" s.open_hour s.close_hour
  else if s.open_hour = 0 then "24h"
  else Printf.sprintf "%d-%d" s.open_hour s.close_hour

(** Each with an invalid cell for the same column. *)
let draw_values rng (s : Pool.screen) =
  let cased = if Rng.below rng 10 = 0 then String.lowercase_ascii else Fun.id in
  let point = pick rng [| ","; "."; "." |] in
  let name = messy_name s (Rng.below rng 20) in
  let venue = messy_venue s.venue (Rng.below rng 4) in
  let times = pick rng [| "x"; " X " |] in
  let separator = pick rng [| ""; ","; " "; "'" |] in
  let short = Rng.below rng 2 = 0 in
  let bar = pick rng [| "|"; " | " |] in
  [
    (cased s.code, "SCR-12A4");
    (name, " ");
    (cased (match s.country with "GB" -> "UK" | country -> country), "XX");
    (s.city, " ");
    (micro_degrees point s.lat, "91.5");
    (micro_degrees point s.lon, "n/a");
    (venue, "billboard");
    (Printf.sprintf "%d%s%d" s.width times s.height, "1080*1920");
    (decimal 2 point s.floor_cents, "-1.50");
    (thousands separator s.weekly_impressions, "12k");
    (messy_hours s ~short, "22:00-06:00");
    (String.concat bar s.tags, "food|disco");
  ]

let draw_cell rng (value, invalid) =
  let fault = Rng.below rng 300 in
  if fault = 0 then ""
  else
    let cell = if fault = 1 then invalid else value in
    let style = Rng.below rng 20 in
    let needs_quotes = String.exists (function ',' | '"' | '\n' -> true | _ -> false) cell in
    let cell = if style < 2 || needs_quotes then "\"" ^ String.replace_all ~sub:"\"" ~by:"\"\"" cell ^ "\"" else cell in
    if style = 1 || style = 2 then "  " ^ cell ^ " " else cell

let draw_row rng screen =
  let cells = List.map (draw_cell rng) (draw_values rng screen) in
  let cells =
    match Rng.below rng 400 with
    | 0 -> List.take (List.length cells - 1) cells
    | 1 -> cells @ [ "x" ]
    | 2 -> List.mapi (fun n cell -> if n = 1 then "\"Old\" Town Hall" else cell) cells
    | _ -> cells
  in
  String.concat "," cells ^ pick rng [| "\n"; "\r\n"; "\r\n" |]

type feed = { text : string; starts : int array  (** where each frame's first row starts *) }

let make_feed () =
  let rng = Rng.create 77 in
  let pool = Pool.make 20_000 2 in
  let text = Buffer.create 4_000_000 in
  let add_frame i screen =
    let start = Buffer.length text in
    Buffer.add_string text (draw_row rng screen);
    if Rng.below rng 25 = 0 then Buffer.add_string text (draw_row rng pool.(Rng.below rng (i + 1)));
    if Rng.below rng 50 = 0 then Buffer.add_string text (pick rng [| "\n"; "  \r\n" |]);
    start
  in
  let starts = Array.mapi add_frame pool in
  Buffer.add_string text "SCR-999999,\"Harbour Street 1";
  { text = Buffer.contents text; starts }

(* --- Hashing *)

let position = function
  | Code -> 0
  | Name -> 1
  | Country -> 2
  | City -> 3
  | Lat -> 4
  | Lon -> 5
  | Venue -> 6
  | Size -> 7
  | Floor -> 8
  | Impressions -> 9
  | Hours -> 10
  | Tags -> 11

let hash_error hash error =
  let add = Hash.add hash in
  match error with
  | Columns { line; found } -> List.iter add [ 0; line; found ]
  | Malformed { line } -> List.iter add [ 1; line ]
  | Missing { line; column } -> List.iter add [ 2; line; position column ]
  | Invalid { line; column; text } ->
      List.iter add [ 3; line; position column ];
      Hash.add_string hash text
  | Duplicate { line; code; first_line } ->
      List.iter add [ 4; line ];
      Hash.add_string hash code;
      add first_line

let hash_frame hash n f =
  Hash.add_float hash f.lat;
  Hash.add_float hash f.lon;
  List.iter (Hash.add hash)
    [ f.width; f.height; f.floor_cents; f.weekly_impressions; f.open_hour; f.close_hour; List.length f.tags ];
  if n mod 8 = 0 then (
    List.iter (Hash.add_string hash) [ f.code; f.name; f.country; f.city; f.venue ];
    List.iter (Hash.add_string hash) f.tags)

let () =
  let { text; starts } = make_feed () in
  Bench.run (fun i ->
      let skipped = Rng.below (Rng.create i) 5000 in
      let frames, errors = ingest text starts.(skipped) in
      let hash = Hash.create () in
      Hash.add hash (Dynarray.length frames);
      Dynarray.iteri (hash_frame hash) frames;
      Hash.add hash (Dynarray.length errors);
      Dynarray.iter (hash_error hash) errors;
      Hash.value hash)
