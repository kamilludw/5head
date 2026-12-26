(* The log that the patterns go over. Arguments are evaluated in no fixed order, so every draw gets a [let] of its own. *)

let levels = [| "DEBUG"; "INFO"; "WARN"; "ERROR" |]
let currencies = [| "EUR"; "GBP"; "SEK" |]
let domains = [| "ads.example"; "cdn.example.net"; "media-hub.example"; "play.example.org"; "signs.example.com" |]

let words =
  [| "api"; "arcade"; "assets"; "bright"; "corner"; "creative"; "daily"; "feed"; "harbour"; "live"; "lobby"; "market";
     "metro"; "north"; "panel"; "plan"; "report"; "screen"; "station"; "v2" |]

let pick rng from = from.(Rng.below rng (Array.length from))

let make_date rng =
  let month = 1 + Rng.below rng 12 in
  let day = 1 + Rng.below rng 28 in
  let hour = Rng.below rng 24 in
  let minute = Rng.below rng 60 in
  let second = Rng.below rng 60 in
  Printf.sprintf "2026-%02d-%02dT%02d:%02d:%02dZ" month day hour minute second

let make_page rng =
  let scheme = if Rng.below rng 5 = 0 then "http" else "https" in
  let word = pick rng words in
  let domain = pick rng domains in
  let depth = 1 + Rng.below rng 3 in
  let path = List.init depth (fun _ -> "/" ^ pick rng words) in
  Printf.sprintf "%s://%s.%s%s" scheme word domain (String.concat "" path)

let make_url rng =
  let page = make_page rng in
  let count = 1 + Rng.below rng 4 in
  let make_parameter _ =
    let name = pick rng words in
    let value = Rng.below rng 1000 in
    Printf.sprintf "%s=%d" name value
  in
  page ^ "?" ^ String.concat "&" (List.init count make_parameter)

let make_email rng =
  let first = pick rng words in
  let separator = if Rng.below rng 2 = 0 then '.' else '+' in
  let last = pick rng words in
  let domain = pick rng domains in
  Printf.sprintf "%s%c%s@%s" first separator last domain

let make_price rng =
  let currency = pick rng currencies in
  let whole = Rng.below rng 5000 in
  let cents = Rng.below rng 100 in
  Printf.sprintf "%s %d.%02d" currency whole cents

let make_ip rng = String.concat "." (List.init 4 (fun _ -> string_of_int (Rng.below rng 300)))

let make_tag rng =
  let word = pick rng words in
  let number = Rng.below rng 20 in
  Printf.sprintf "#%s_%d" word number

let make_text rng =
  match Rng.below rng 8 with
  | 0 ->
      let url = make_url rng in
      let ip = make_ip rng in
      let took = Rng.below rng 900 in
      Printf.sprintf "GET %s from %s took %d ms" url ip took
  | 1 ->
      let price = make_price rng in
      let ip = make_ip rng in
      let first = make_tag rng in
      let second = make_tag rng in
      Printf.sprintf "bid %s for %s %s %s" price ip first second
  | 2 ->
      let sender = make_email rng in
      let recipient = make_email rng in
      Printf.sprintf "mail from %s to %s sent" sender recipient
  | 3 ->
      let number = Rng.below rng 100_000 in
      let price = make_price rng in
      let date = make_date rng in
      Printf.sprintf "invoice %d total %s due %s" number price date
  | 4 ->
      let ip = make_ip rng in
      let minor = Rng.below rng 20 in
      let patch = Rng.below rng 100 in
      let build = Rng.below rng 10_000 in
      Printf.sprintf "player %s restarted, version 4.%d.%d build %d" ip minor patch build
  | 5 ->
      let page = make_page rng in
      let url = make_url rng in
      Printf.sprintf "redirect %s to %s" page url
  | 6 ->
      let number = Rng.below rng 100 in
      let price = Rng.below rng 500 in
      let address = Rng.below rng 1000 in
      Printf.sprintf "skipped #%d, not a price: EUR %d, not an address: %d@ or 1.2.3" number price address
  | _ ->
      let entries = Rng.below rng 5000 in
      let screens = Rng.below rng 300 in
      Printf.sprintf "queue has %d entries, %d screens are waiting" entries screens

let make_line rng =
  let date = make_date rng in
  let level = pick rng levels in
  let text = make_text rng in
  Printf.sprintf "%s %s %s\n" date level text
