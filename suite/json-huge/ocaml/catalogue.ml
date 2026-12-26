type daypart = Morning | Day | Evening | Night
type contact = { email : string; phone : string option }
type address = { street : string; zip : string option; city : string; country : string }
type rate = { daypart : daypart; cpm : int; min_spend : int option }
type photo = { url : string; width : int; height : int }

type panel = {
  code : string;
  label : string option;
  size : int * int;
  audio : bool;
  installed : string option;
  hours : (int * int) list;  (** opening and closing hour, Monday first *)
  rates : rate list;
  weekly : int;
  blocked : int list;
  tags : string list;
  photos : photo list option;
}

type site = {
  reference : string;
  address : address;
  venue : string;
  position : int * int;  (** latitude and longitude in millionths of a degree *)
  notes : string option;
  panels : panel list;
}

type network = { id : int; name : string; contact : contact; sites : site list }
type t = { owner : string; generated_at : int; networks : network list }

let dayparts = [ Morning; Day; Evening; Night ]
let name_of_daypart = function Morning -> "morning" | Day -> "day" | Evening -> "evening" | Night -> "night"

(* Reading *)

let string name = Json.member name Json.to_string
let natural name = Json.member name Json.to_natural
let optional name to_value = Json.member name (Json.to_option to_value)
let list name to_item = Json.member name (Json.to_list to_item)

let to_daypart json =
  match Json.to_string json with
  | "morning" -> Morning
  | "day" -> Day
  | "evening" -> Evening
  | "night" -> Night
  | other -> raise (Json.Error ("unknown daypart " ^ other))

let to_contact json =
  let members = Json.to_members json in
  { email = string "email" members; phone = optional "phone" Json.to_string members }

let to_address json =
  let members = Json.to_members json in
  {
    street = string "street" members;
    zip = optional "zip" Json.to_string members;
    city = string "city" members;
    country = string "country" members;
  }

let to_rate json =
  let members = Json.to_members json in
  {
    daypart = Json.member "daypart" to_daypart members;
    cpm = natural "cpm" members;
    min_spend = optional "minSpend" Json.to_natural members;
  }

let to_photo json =
  let members = Json.to_members json in
  { url = string "url" members; width = natural "width" members; height = natural "height" members }

let to_panel json =
  let members = Json.to_members json in
  {
    code = string "code" members;
    label = optional "label" Json.to_string members;
    size = Json.member "size" (Json.to_pair Json.to_natural) members;
    audio = Json.member "audio" Json.to_bool members;
    installed = optional "installed" Json.to_string members;
    hours = list "hours" (Json.to_pair Json.to_natural) members;
    rates = list "rates" to_rate members;
    weekly = natural "weekly" members;
    blocked = list "blocked" Json.to_natural members;
    tags = list "tags" Json.to_string members;
    photos = optional "photos" (Json.to_list to_photo) members;
  }

let to_site json =
  let members = Json.to_members json in
  {
    reference = string "ref" members;
    address = Json.member "address" to_address members;
    venue = string "venue" members;
    position = Json.member "position" (Json.to_pair Json.to_int) members;
    notes = optional "notes" Json.to_string members;
    panels = list "panels" to_panel members;
  }

let to_network json =
  let members = Json.to_members json in
  {
    id = natural "id" members;
    name = string "name" members;
    contact = Json.member "contact" to_contact members;
    sites = list "sites" to_site members;
  }

let of_json json =
  let members = Json.to_members json in
  {
    owner = string "owner" members;
    generated_at = natural "generatedAt" members;
    networks = list "networks" to_network members;
  }

(* Writing *)

let of_optional_string = Json.of_option Json.of_string

let of_rate { daypart; cpm; min_spend } =
  `Assoc
    [
      ("daypart", `String (name_of_daypart daypart)); ("cpm", `Int cpm); ("minSpend", Json.of_option Json.of_int min_spend);
    ]

let of_photo { url; width; height } = `Assoc [ ("url", `String url); ("width", `Int width); ("height", `Int height) ]

let of_panel panel =
  let photos = Option.fold panel.photos ~none:[] ~some:(fun photos -> [ ("photos", Json.of_list of_photo photos) ]) in
  `Assoc
    ([
       ("code", `String panel.code);
       ("label", of_optional_string panel.label);
       ("size", Json.of_pair Json.of_int panel.size);
       ("audio", `Bool panel.audio);
       ("installed", of_optional_string panel.installed);
       ("hours", Json.of_list (Json.of_pair Json.of_int) panel.hours);
       ("rates", Json.of_list of_rate panel.rates);
       ("weekly", `Int panel.weekly);
       ("blocked", Json.of_list Json.of_int panel.blocked);
       ("tags", Json.of_list Json.of_string panel.tags);
     ]
    @ photos)

let of_address { street; zip; city; country } =
  `Assoc
    [ ("street", `String street); ("zip", of_optional_string zip); ("city", `String city); ("country", `String country) ]

let of_site { reference; address; venue; position; notes; panels } =
  `Assoc
    [
      ("ref", `String reference);
      ("address", of_address address);
      ("venue", `String venue);
      ("position", Json.of_pair Json.of_int position);
      ("notes", of_optional_string notes);
      ("panels", Json.of_list of_panel panels);
    ]

let of_network { id; name; contact = { email; phone }; sites } =
  `Assoc
    [
      ("id", `Int id);
      ("name", `String name);
      ("contact", `Assoc [ ("email", `String email); ("phone", of_optional_string phone) ]);
      ("sites", Json.of_list of_site sites);
    ]

let to_json { owner; generated_at; networks } =
  `Assoc
    [
      ("owner", `String owner); ("generatedAt", `Int generated_at); ("networks", Json.of_list of_network networks);
    ]
