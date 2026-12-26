(* Half a million plays, held as columns. *)

module String_table = Hashtbl.Make (String)

let row_count = 500_000
let screen_count = 20_000
let campaign_count = 1500
let day_count = 90
let seasons = [| "spring"; "summer"; "autumn"; "winter" |]
let products = [| "coffee"; "shoes"; "phone"; "car"; "bank"; "travel"; "juice"; "games"; "books"; "music"; "pizza"; "garden" |]
let play_seconds = [| 5; 10; 15; 20; 30 |]

(** Text with a dictionary: [codes] has the place of each row's value in [values]. *)
type text_column = { values : string array; codes : int array }

type t = {
  day : int array;
  hour : int array;
  seconds : int array;
  impressions : int array;
  cents : int array;
  country : text_column;
  city : text_column;
  venue : text_column;
  format : text_column;
  campaign : text_column;
  advertiser : text_column;
}

type campaign = { name : string; advertiser : string }

type play = {
  screen : Pool.screen;
  campaign : campaign;
  hour : int;
  seconds : int;
  impressions : int;
  cents : int;
}

let draw_campaign rng c =
  let season = seasons.(Rng.below rng 4) in
  let product = products.(Rng.below rng 12) in
  let advertiser = Printf.sprintf "advertiser %d" (Rng.below rng 200) in
  { name = Printf.sprintf "%s %s %d" season product c; advertiser }

let draw_play rng (pool : Pool.screen array) campaigns =
  let u = Rng.float rng in
  let screen = pool.(Float.to_int (u *. u *. Float.of_int screen_count)) in
  let v = Rng.float rng in
  let campaign = campaigns.(Float.to_int (v *. v *. Float.of_int campaign_count)) in
  let hour = screen.open_hour + Rng.below rng (screen.close_hour - screen.open_hour) in
  let seconds = play_seconds.(Rng.below rng 5) in
  let impressions = 1 + (screen.weekly_impressions * (50 + Rng.below rng 100) / 10_000) in
  let cents = 1 + (screen.floor_cents * (100 + Rng.below rng 200) / 1000) in
  { screen; campaign; hour; seconds; impressions; cents }

let text_column text_of plays =
  let values = Dynarray.create () in
  let code_of = String_table.create 256 in
  let encode play =
    let text = text_of play in
    match String_table.find_opt code_of text with
    | Some code -> code
    | None ->
        let code = Dynarray.length values in
        Dynarray.add_last values text;
        String_table.add code_of text code;
        code
  in
  let codes = Array.map encode plays in
  { values = Dynarray.to_array values; codes }

let make () =
  let campaigns = Array.init campaign_count (draw_campaign (Rng.create 6)) in
  let pool = Pool.make screen_count 5 in
  let rng = Rng.create 7 in
  let plays = Array.init row_count (fun _ -> draw_play rng pool campaigns) in
  {
    day = Array.init row_count (fun row -> row * day_count / row_count);
    hour = Array.map (fun play -> play.hour) plays;
    seconds = Array.map (fun play -> play.seconds) plays;
    impressions = Array.map (fun play -> play.impressions) plays;
    cents = Array.map (fun play -> play.cents) plays;
    country = text_column (fun play -> play.screen.country) plays;
    city = text_column (fun play -> play.screen.city) plays;
    venue = text_column (fun play -> play.screen.venue) plays;
    format = text_column (fun play -> Printf.sprintf "%dx%d" play.screen.width play.screen.height) plays;
    campaign = text_column (fun play -> play.campaign.name) plays;
    advertiser = text_column (fun play -> play.campaign.advertiser) plays;
  }
