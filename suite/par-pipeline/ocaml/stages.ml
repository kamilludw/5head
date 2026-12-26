module Table = Hashtbl.Make (String)

let advertisers =
  [| "Burger Barn"; "City Theatre"; "Fjord Water"; "Lumen Energy"; "Nordic Air"; "Oak Bank"; "Pixel Phones";
     "Swift Parcels"; "Tiger Cola"; "Vela Optics" |]

let dayparts = [| "night"; "morning"; "day"; "evening" |]

type rejects = { unreadable : int; forged : int; unknown : int }
type 'play batch = { plays : 'play list; rejects : rejects }

type play = {
  id : int;
  time : int;
  screen : string;
  campaign : string;
  shown_ms : int;
  is_ok : bool;
  signature : string;
}

type enriched_play = {
  id : int;
  time : int;
  screen : string;
  campaign : string;
  advertiser : string;
  country : string;
  venue : string;
  daypart : string;
  is_qualified : bool;
  impressions : int;
  revenue_cents : int;
}

(* Stage 1: parse. *)

(** [int_of_string] alone would also take [0x1f] and [1_000]. *)
let parse_number digits =
  if String.for_all (function '0' .. '9' -> true | _ -> false) digits then int_of_string_opt digits else None

let parse_play line id =
  match String.split_on_char '|' line with
  | [ time; screen; campaign; shown_ms; (("ok" | "failed") as status); signature ] when String.length signature = 8 -> (
      match (parse_number time, parse_number shown_ms) with
      | Some time, Some shown_ms ->
          Some { id; time; screen; campaign; shown_ms; is_ok = String.equal status "ok"; signature }
      | _ -> None)
  | _ -> None

let parse_block text block =
  let lines = String.split_on_char '\n' text in
  let first_id = block * Play_log.block_lines in
  let plays = List.filter_mapi (fun n line -> parse_play line (first_id + n)) lines in
  { plays; rejects = { unreadable = List.length lines - List.length plays; forged = 0; unknown = 0 } }

(* Stage 2: enrich. *)

type terms = { advertiser : string; cpm_cents : int; min_shown_ms : int }

(** What plays are looked up in. *)
type tables = { screens : (Pool.screen * int array) Table.t; campaigns : terms Table.t }

let make_tables pool =
  let rng = Rng.create 2 in
  let draw_terms () =
    let advertiser = advertisers.(Rng.below rng (Array.length advertisers)) in
    let cpm_cents = 200 + Rng.below rng 1800 in
    let min_shown_ms = 2000 + Rng.below rng 6000 in
    { advertiser; cpm_cents; min_shown_ms }
  in
  let screens = Table.create (Array.length pool) in
  Array.iter (fun (screen : Pool.screen) -> Table.add screens screen.code (screen, Pool.hourly_impressions screen)) pool;
  let campaigns = Table.create Play_log.campaign_count in
  for n = 0 to Play_log.campaign_count - 1 do
    Table.add campaigns (Play_log.campaign_name n) (draw_terms ())
  done;
  { screens; campaigns }

type refusal = Forged | Unknown

let enrich_play tables ({ id; time; screen; campaign; shown_ms; is_ok; signature } : play) =
  let expected = Play_log.format_signature (Play_log.sign ~screen ~campaign ~time ~shown_ms) in
  if not (String.equal expected signature) then Error Forged
  else
    match (Table.find_opt tables.screens screen, Table.find_opt tables.campaigns campaign) with
    | Some ({ country; venue; _ }, hourly), Some { advertiser; cpm_cents; min_shown_ms } ->
        (* 1970 began on a Thursday; the week of the table begins on Monday. *)
        let hour = ((time / 3600) + 72) mod 168 in
        let daypart = dayparts.(hour mod 24 / 6) in
        let impressions = hourly.(hour) * shown_ms / 60_000 in
        let is_qualified = is_ok && shown_ms >= min_shown_ms in
        let revenue_cents = if is_qualified then impressions * cpm_cents / 1000 else 0 in
        Ok { id; time; screen; campaign; advertiser; country; venue; daypart; is_qualified; impressions; revenue_cents }
    | _ -> Error Unknown

let enrich tables { plays; rejects } =
  let enrich_or_refuse play =
    match enrich_play tables play with Ok enriched -> Either.Left enriched | Error refusal -> Either.Right refusal
  in
  let plays, refusals = List.partition_map enrich_or_refuse plays in
  let forged, unknown = List.partition (function Forged -> true | Unknown -> false) refusals in
  { plays; rejects = { rejects with forged = List.length forged; unknown = List.length unknown } }

(* Stage 3: aggregate. *)

type place_totals = {
  mutable plays : int;
  mutable qualified : int;
  mutable impressions : int;
  mutable revenue_cents : int;
}

type campaign_totals = {
  advertiser : string;
  mutable plays : int;
  mutable revenue_cents : int;
  screens : unit Table.t;
  mutable last : enriched_play;  (** The latest, then the one with the highest id. *)
}

type totals = { mutable rejects : rejects; places : place_totals Table.t; campaigns : campaign_totals Table.t }

let make_totals () =
  { rejects = { unreadable = 0; forged = 0; unknown = 0 }; places = Table.create 256; campaigns = Table.create 512 }

let find_or_add table key make =
  match Table.find_opt table key with
  | Some value -> value
  | None ->
      let value = make () in
      Table.add table key value;
      value

let is_later (a : enriched_play) (b : enriched_play) = a.time > b.time || (a.time = b.time && a.id > b.id)

let add_play totals (play : enriched_play) =
  let place =
    let key = String.concat "/" [ play.country; play.venue; play.daypart ] in
    find_or_add totals.places key (fun () -> { plays = 0; qualified = 0; impressions = 0; revenue_cents = 0 })
  in
  place.plays <- place.plays + 1;
  place.qualified <- place.qualified + Bool.to_int play.is_qualified;
  place.impressions <- place.impressions + play.impressions;
  place.revenue_cents <- place.revenue_cents + play.revenue_cents;
  let campaign =
    find_or_add totals.campaigns play.campaign (fun () ->
        { advertiser = play.advertiser; plays = 0; revenue_cents = 0; screens = Table.create 64; last = play })
  in
  campaign.plays <- campaign.plays + 1;
  campaign.revenue_cents <- campaign.revenue_cents + play.revenue_cents;
  Table.replace campaign.screens play.screen ();
  if is_later play campaign.last then campaign.last <- play

let add_batch (totals : totals) ({ plays; rejects = { unreadable; forged; unknown } } : enriched_play batch) =
  let before = totals.rejects in
  totals.rejects <-
    { unreadable = before.unreadable + unreadable; forged = before.forged + forged; unknown = before.unknown + unknown };
  List.iter (add_play totals) plays
