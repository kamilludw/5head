open Catalogue

type query = { min_weekly : int; excluded_venue : string; budget : int; markup_pct : int }
type totals = { panels : int; weekly : int }
type cpms = { morning : int option; day : int option; evening : int option; night : int option }

type item = {
  id : string;
  title : string option;
  network : int;
  site : string;
  street : string;
  zip : string option;
  lat : int;
  lon : int;
  width : int;
  height : int;
  audio : bool;
  since : string option;
  open_hours : int;
  weekly : int;
  blocked_mask : int;
  cpms : cpms;
  tags : string list;
  photo : string option;
  notes : string option;
}

type venue_group = {
  venue : string;
  totals : totals;
  lowest_cpm : int option;
  highest_cpm : int option;
  items : item list;
}

type city_group = { city : string; totals : totals; venues : venue_group list }
type country_group = { country : string; totals : totals; cities : city_group list }

type network_summary = {
  id : int;
  name : string;
  email : string;
  phone : string option;
  site_count : int;
  totals : totals;
}

type t = {
  owner : string;
  generated_at : int;
  totals : totals;
  countries : country_group list;
  networks : network_summary list;
}

module By_name = Hashtbl.Make (String)

let sum_totals totals_of groups =
  List.fold_left
    (fun (sum : totals) group ->
      let { panels; weekly } : totals = totals_of group in
      { panels = sum.panels + panels; weekly = sum.weekly + weekly })
    { panels = 0; weekly = 0 } groups

(** The first of equals. *)
let largest_photo photos =
  let pixels (photo : photo) = photo.width * photo.height in
  match photos with
  | [] -> None
  | first :: others ->
      let larger best photo = if pixels photo > pixels best then photo else best in
      Some (List.fold_left larger first others)

let make_cpms rates query =
  let add cpms { daypart; cpm; min_spend } =
    if Option.value min_spend ~default:0 > query.budget then cpms
    else
      let price = Some (cpm * (100 + query.markup_pct) / 100) in
      match daypart with
      | Morning -> { cpms with morning = price }
      | Day -> { cpms with day = price }
      | Evening -> { cpms with evening = price }
      | Night -> { cpms with night = price }
  in
  List.fold_left add { morning = None; day = None; evening = None; night = None } rates

let make_item query (network : network) (site : site) (panel : panel) =
  let lat, lon = site.position in
  let width, height = panel.size in
  {
    id = panel.code;
    title = panel.label;
    network = network.id;
    site = site.reference;
    street = site.address.street;
    zip = site.address.zip;
    lat;
    lon;
    width;
    height;
    audio = panel.audio;
    since = panel.installed;
    open_hours = List.fold_left (fun sum (opens, closes) -> sum + closes - opens) 0 panel.hours;
    weekly = panel.weekly;
    blocked_mask = List.fold_left (fun mask category -> mask lor (1 lsl category)) 0 panel.blocked;
    cpms = make_cpms panel.rates query;
    tags = panel.tags;
    photo = Option.bind panel.photos largest_photo |> Option.map (fun (photo : photo) -> photo.url);
    notes = site.notes;
  }

let find_or_add table name create =
  match By_name.find_opt table name with
  | Some value -> value
  | None ->
      let value = create () in
      By_name.add table name value;
      value

let sorted_groups table make_group =
  By_name.to_seq table |> List.of_seq
  |> List.sort (fun (a, _) (b, _) -> String.compare a b)
  |> List.map (fun (name, members) -> make_group name members)

let make_venue_group venue items =
  let busiest_first (a : item) (b : item) =
    match Int.compare b.weekly a.weekly with 0 -> String.compare a.id b.id | order -> order
  in
  let items = List.sort busiest_first (Dynarray.to_list items) in
  let prices = List.concat_map (fun { cpms = { morning; day; evening; night }; _ } -> [ morning; day; evening; night ]) items in
  let extreme choose =
    List.fold_left
      (fun best price -> match (best, price) with Some a, Some b -> Some (choose a b) | None, _ -> price | _, None -> best)
      None prices
  in
  let totals = sum_totals (fun (item : item) -> { panels = 1; weekly = item.weekly }) items in
  { venue; totals; lowest_cpm = extreme Int.min; highest_cpm = extreme Int.max; items }

let make_city_group city by_venue =
  let venues = sorted_groups by_venue make_venue_group in
  { city; totals = sum_totals (fun (group : venue_group) -> group.totals) venues; venues }

let make_country_group country by_city =
  let cities = sorted_groups by_city make_city_group in
  { country; totals = sum_totals (fun (group : city_group) -> group.totals) cities; cities }

let make (catalogue : Catalogue.t) query =
  let by_country = By_name.create 16 in
  let add_site (network : network) (site : site) =
    if String.equal site.venue query.excluded_venue then []
    else begin
      let matching = List.filter (fun (panel : panel) -> panel.weekly >= query.min_weekly) site.panels in
      List.iter
        (fun panel ->
          let by_city = find_or_add by_country site.address.country (fun () -> By_name.create 16) in
          let by_venue = find_or_add by_city site.address.city (fun () -> By_name.create 16) in
          let items = find_or_add by_venue site.venue Dynarray.create in
          Dynarray.add_last items (make_item query network site panel))
        matching;
      matching
    end
  in
  let summarise (network : network) =
    let matching = List.concat_map (add_site network) network.sites in
    {
      id = network.id;
      name = network.name;
      email = network.contact.email;
      phone = network.contact.phone;
      site_count = List.length network.sites;
      totals = sum_totals (fun (panel : panel) -> { panels = 1; weekly = panel.weekly }) matching;
    }
  in
  let busiest_first (a : network_summary) (b : network_summary) =
    match Int.compare b.totals.weekly a.totals.weekly with 0 -> Int.compare a.id b.id | order -> order
  in
  let networks = List.sort busiest_first (List.map summarise catalogue.networks) in
  let countries = sorted_groups by_country make_country_group in
  let totals = sum_totals (fun (group : country_group) -> group.totals) countries in
  { owner = catalogue.owner; generated_at = catalogue.generated_at; totals; countries; networks }

(* Writing. Members that are null are left out. *)

let of_optional_string = Json.of_option Json.of_string
let of_optional_int = Json.of_option Json.of_int
let members_of_totals ({ panels; weekly } : totals) = [ ("panels", `Int panels); ("weekly", `Int weekly) ]

let of_cpms { morning; day; evening; night } =
  Json.compact
    [
      ("morning", of_optional_int morning);
      ("day", of_optional_int day);
      ("evening", of_optional_int evening);
      ("night", of_optional_int night);
    ]

let of_item (item : item) =
  Json.compact
    [
      ("id", `String item.id);
      ("title", of_optional_string item.title);
      ("network", `Int item.network);
      ("site", `String item.site);
      ("street", `String item.street);
      ("zip", of_optional_string item.zip);
      ("lat", `Int item.lat);
      ("lon", `Int item.lon);
      ("width", `Int item.width);
      ("height", `Int item.height);
      ("orientation", `String (if item.height > item.width then "portrait" else "landscape"));
      ("audio", `Bool item.audio);
      ("since", of_optional_string item.since);
      ("openHours", `Int item.open_hours);
      ("weekly", `Int item.weekly);
      ("blockedMask", `Int item.blocked_mask);
      ("cpm", of_cpms item.cpms);
      ("tags", if List.is_empty item.tags then `Null else Json.of_list Json.of_string item.tags);
      ("photo", of_optional_string item.photo);
      ("notes", of_optional_string item.notes);
    ]

let of_venue_group { venue; totals; lowest_cpm; highest_cpm; items } =
  Json.compact
    ((("venue", `String venue) :: members_of_totals totals)
    @ [
        ("lowestCpm", of_optional_int lowest_cpm);
        ("highestCpm", of_optional_int highest_cpm);
        ("items", Json.of_list of_item items);
      ])

let of_city_group { city; totals; venues } =
  `Assoc ((("city", `String city) :: members_of_totals totals) @ [ ("venues", Json.of_list of_venue_group venues) ])

let of_country_group { country; totals; cities } =
  `Assoc ((("country", `String country) :: members_of_totals totals) @ [ ("cities", Json.of_list of_city_group cities) ])

let of_network_summary { id; name; email; phone; site_count; totals } =
  Json.compact
    ([
       ("id", `Int id);
       ("name", `String name);
       ("email", `String email);
       ("phone", of_optional_string phone);
       ("sites", `Int site_count);
     ]
    @ members_of_totals totals)

let to_json { owner; generated_at; totals; countries; networks } =
  `Assoc
    ([ ("owner", `String owner); ("generatedAt", `Int generated_at) ]
    @ members_of_totals totals
    @ [
        ("countries", Json.of_list of_country_group countries); ("networks", Json.of_list of_network_summary networks);
      ])
