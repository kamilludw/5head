open Catalogue

let sites_per_network = 160

let networks =
  [|
    "Nordlicht Außenwerbung";
    "Café Média";
    "Gebrüder \"Groß\" & Söhne";
    "Österreich Plakat";
    "Señal Urbana";
    "Tromsø Skjerm";
    "Big Screen 🎬 Co";
    "Škoda & Čapek";
  |]

let labels =
  [|
    "Foyer – north";
    "Główne wejście";
    "Lift \"B\"";
    "Quai n° 4";
    "Food court ☕";
    "Übergang Süd";
    "Rolltreppe ↑";
    "Kassen 1/2";
  |]

let notes =
  [|
    "Ring \"Haus C\",\nthen ask for Zoë.";
    "Path: C:\\signage\\player";
    "Ladder needed\t(3 m)";
    "Clé à la réception";
    "Gate closes at 18:00";
    "Пропуск нужен";
  |]

(* Fields are evaluated in no fixed order, so every draw gets a [let] of its own. *)

let pick rng options = options.(Rng.below rng (Array.length options))

(** [None] once in [n] times on average. *)
let unless_one_in n rng draw = if Rng.below rng n <> 0 then Some (draw ()) else None

let draw_installed rng =
  let year = 10 + Rng.below rng 16 in
  let month = 1 + Rng.below rng 9 in
  Printf.sprintf "20%d-0%d-%d" year month (10 + Rng.below rng 19)

let draw_hours rng =
  let opens = Rng.below rng 9 in
  (opens, 18 + Rng.below rng 7)

let draw_rate rng (screen : Pool.screen) daypart =
  let cpm = screen.floor_cents + Rng.below rng 1500 in
  { daypart; cpm; min_spend = unless_one_in 2 rng (fun () -> Rng.below rng 200_000) }

let draw_photo rng code k =
  let url = Printf.sprintf "https://img.example.com/%s/%d.jpg?v=%d" code (k + 1) (Rng.below rng 1000) in
  let width = 400 * (1 + Rng.below rng 4) in
  { url; width; height = 300 * (1 + Rng.below rng 4) }

let draw_panel rng (screen : Pool.screen) k =
  let code = Printf.sprintf "%s-%d" screen.code (k + 1) in
  let label = unless_one_in 3 rng (fun () -> pick rng labels) in
  let audio = Rng.below rng 5 = 0 in
  let installed = unless_one_in 4 rng (fun () -> draw_installed rng) in
  let hours = List.init 7 (fun _ -> draw_hours rng) in
  let offered = List.filter (fun _ -> Rng.below rng 4 <> 0) dayparts in
  let rates = List.map (draw_rate rng screen) offered in
  let weekly = screen.weekly_impressions + Rng.below rng 50_000 in
  let blocked = List.init (Rng.below rng 5) (fun _ -> Rng.below rng 24) in
  let photos = unless_one_in 3 rng (fun () -> List.init (1 + Rng.below rng 3) (draw_photo rng code)) in
  let size = (screen.width, screen.height) in
  { code; label; size; audio; installed; hours; rates; weekly; blocked; tags = screen.tags; photos }

let in_millionths degrees = Float.to_int (Float.floor (degrees *. 1_000_000.))

let draw_site rng (screen : Pool.screen) =
  let zip = unless_one_in 4 rng (fun () -> Int.to_string (10_000 + Rng.below rng 90_000)) in
  let notes = if Rng.below rng 3 = 0 then Some (pick rng notes) else None in
  let panels = List.init (1 + Rng.below rng 3) (draw_panel rng screen) in
  {
    reference = Printf.sprintf "SITE-%d" screen.id;
    address = { street = screen.name; zip; city = screen.city; country = screen.country };
    venue = screen.venue;
    position = (in_millionths screen.lat, in_millionths screen.lon);
    notes;
    panels;
  }

let draw_network rng pool k =
  let id = k + 1 in
  let name = Printf.sprintf "%s %d" (pick rng networks) id in
  let phone = unless_one_in 3 rng (fun () -> Printf.sprintf "+00 %d" (100_000 + Rng.below rng 900_000)) in
  let screens = Array.to_list (Array.sub pool (k * sites_per_network) sites_per_network) in
  { id; name; contact = { email = Printf.sprintf "sales%d@example.com" id; phone }; sites = List.map (draw_site rng) screens }

let draw_catalogue pool =
  let rng = Rng.create 2 in
  {
    owner = "Überblick \"Alles\" \\ Tout";
    generated_at = 1_798_000_000;
    networks = List.init (Array.length pool / sites_per_network) (draw_network rng pool);
  }

let draw_query rng : Report.query =
  let min_weekly = Rng.below rng 100_000 in
  let excluded_venue = pick rng Pool.venues in
  let budget = Rng.below rng 100_000 in
  { min_weekly; excluded_venue; budget; markup_pct = Rng.below rng 40 }

let () =
  let source = Yojson.Basic.to_string (Catalogue.to_json (draw_catalogue (Pool.make 8000 1))) in
  Bench.run (fun i ->
      let query = draw_query (Rng.create i) in
      let catalogue = Catalogue.of_json (Yojson.Basic.from_string source) in
      let text = Yojson.Basic.to_string (Report.to_json (Report.make catalogue query)) in
      let hash = Hash.create () in
      if i mod 8 = 7 then Hash.add_bytes hash (String.to_bytes text) else Hash.add hash (String.length text);
      Hash.value hash)
