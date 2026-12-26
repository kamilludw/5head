let text_count = 5
let lines_per_text = 8000

let name_words =
  [| "HARBOUR"; "station"; "mARKET"; "café"; "Straße"; "été"; "garden"; "QUEEN"; "north"; "bRidge"; "Ærø"; "MILL";
     "señora"; "church"; "KÖNIG"; "arcade"; "über"; "terminal"; "EAST"; "øst"; "platform"; "Tower"; "lÅNG"; "exit" |]

let cities =
  [| "Barcor"; "Dunel"; "Fengar"; "Holing"; "Jorkir"; "Lunmar"; "Noros"; "Pelquin"; "Rossund"; "Torul"; "Verwick"; "Yarzel" |]

let regions = [| "North"; "East"; "South"; "West"; "Central"; "Coast"; "Hills"; "Islands" |]

let ascii_words =
  [| "the"; "screen"; "shows"; "new"; "offers"; "every"; "morning"; "and"; "news"; "at"; "night"; "before"; "trains";
     "leave"; "for"; "city"; "centre"; "with"; "fresh"; "coffee"; "near"; "platform"; "open"; "until"; "late"; "weekend";
     "tickets"; "from"; "today"; "only" |]

let latin_words =
  [| "café"; "crème"; "brûlée"; "smørrebrød"; "naïve"; "garçon"; "señor"; "für"; "grün"; "größe"; "dès"; "à" |]

let emoji = [| "🎉"; "🚆"; "☕"; "🎬"; "🍕"; "👍🏽" |]
let tags = [| "24h"; "indoor"; "outdoor"; "transit"; "premium"; "food"; "night"; "tourist"; "corner"; "roadside" |]
let replacements = [| "big"; "très"; "evening"; "🌙"; "x"; "fjord" |]
let message_words = Array.append ascii_words latin_words
let pick rng words = words.(Rng.below rng (Array.length words))
let pick_many rng words count = List.init count (fun _ -> pick rng words)

let make_message rng =
  let count = 10 + Rng.below rng 12 in
  let make_word _ =
    let words = match Rng.below rng 12 with 0 -> emoji | 1 | 2 | 3 -> latin_words | _ -> ascii_words in
    let word = pick rng words in
    if Rng.below rng 6 = 0 then word ^ "  " else word ^ " "
  in
  String.trim (String.concat "" (List.init count make_word))

let make_line rng n =
  let code = Printf.sprintf "SCR-%d" ((n * 7) + Rng.below rng 7) in
  let name_length = 2 + Rng.below rng 4 in
  let name = String.concat " " (pick_many rng name_words name_length) in
  let city = pick rng cities in
  let region = pick rng regions in
  let message = make_message rng in
  let tag_count = Rng.below rng 6 in
  let tags = String.concat ", " (pick_many rng tags tag_count) in
  let surround field =
    let before = Rng.below rng 3 in
    let after = Rng.below rng 3 in
    String.make before ' ' ^ field ^ String.make after ' '
  in
  String.concat ";" (List.map surround [ code; name; city ^ ", " ^ region; message; tags ])

let make_text seed =
  let rng = Rng.create seed in
  String.concat "\n" (List.init lines_per_text (make_line rng))

type row = { city : string; region : string; code : string; text : string; has_word : bool }
type edit = { word : string; replacement : string; limit : int }

let draw_edit rng =
  let word = pick rng message_words in
  let replacement = pick rng replacements in
  let limit = 30 + Rng.below rng 60 in
  { word; replacement; limit }

let count_code_points text =
  let is_first byte = Char.code byte land 0xc0 <> 0x80 in
  String.fold_left (fun count byte -> if is_first byte then count + 1 else count) 0 text

let pad_left width fill text = String.make (Int.max 0 (width - String.length text)) fill ^ text
let pad_right width text = text ^ String.make (Int.max 0 (width - count_code_points text)) ' '

(** Only ASCII letters change. *)
let title_case text =
  let starts_word i = i = 0 || text.[i - 1] = ' ' in
  String.mapi (fun i c -> if starts_word i then Char.uppercase_ascii c else Char.lowercase_ascii c) text

(** The limit is in code points. *)
let truncate limit text =
  let rec cut at count =
    if at = String.length text then text
    else if count = limit then String.take_first at text ^ "…"
    else cut (at + Uchar.utf_decode_length (String.get_utf_8_uchar text at)) (count + 1)
  in
  cut 0 0

let split_trimmed separator text = List.map String.trim (String.split_on_char separator text)

(** Preparing the search for the word once is worth it, hence the two functions in one. *)
let make_tidier { word; replacement; limit } =
  let has_word = String.includes ~affix:word in
  let replace = String.replace_all ~sub:word ~by:replacement in
  let tidy_message message =
    replace message |> String.split_on_char ' '
    |> List.filter (fun word -> not (String.is_empty word))
    |> List.rev |> String.concat " " |> truncate limit
  in
  fun line ->
    match split_trimmed ';' line with
    | [ code; name; place; message; tags ] ->
        let code = pad_left 8 '0' (String.drop_first 4 code) in
        let name = pad_right 32 (title_case name) in
        let city, region =
          match String.split_on_char ',' place with
          | [ city; region ] -> (city, String.trim region)
          | _ -> failwith "a place has a city and a region"
        in
        let tags = String.concat "|" (split_trimmed ',' tags) in
        let text = String.concat ";" [ code; name; tidy_message message; tags ] in
        { city; region; code; text; has_word = has_word message }
    | _ -> failwith "a line has five fields"

let compare_places a b =
  match String.compare a.city b.city with 0 -> String.compare a.region b.region | order -> order

let compare_rows a b = match compare_places a b with 0 -> String.compare a.code b.code | order -> order

(** The texts of the rows, with a heading before the first of each place. *)
let with_headings rows =
  let add (lines, before) row =
    let is_same_place = match before with Some before -> compare_places before row = 0 | None -> false in
    let lines = if is_same_place then lines else Printf.sprintf "# %s/%s" row.region row.city :: lines in
    (row.text :: lines, Some row)
  in
  let lines, _ = List.fold_left add ([], None) rows in
  List.rev lines

let () =
  let texts = Array.init text_count (fun t -> make_text (t + 1)) in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let text = pick rng texts in
      let edit = draw_edit rng in
      let rows = List.map (make_tidier edit) (String.split_on_char '\n' text) in
      let output = String.concat "\n" (with_headings (List.sort compare_rows rows)) in
      let hash = Hash.create () in
      Hash.add hash (String.find_all ~sub:edit.word (fun _ count -> count + 1) text 0);
      Hash.add hash (List.length (List.filter (fun row -> row.has_word) rows));
      if i mod 8 = 7 then Hash.add_bytes hash (Bytes.of_string output) else Hash.add hash (String.length output);
      Hash.value hash)
