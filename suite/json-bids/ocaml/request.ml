(* The incoming dialect; fields the adapter has no use for are left out. *)

type publisher = { id : string option }

type dooh = {
  id : string option;
  name : string option;
  venuetype : string list option;
  publisher : publisher option;
}

type geo = { lat : int option; lon : int option; country : string option; city : string option }
type device = { w : int option; h : int option; geo : geo option }
type supply_node = { asi : string; sid : string }
type supply_chain = { nodes : supply_node list }
type source = { schain : supply_chain option }
type quantity = { multiplier : int }

type video = {
  mimes : string list;
  minduration : int option;
  maxduration : int option;
  w : int option;
  h : int option;
}

type banner = { mimes : string list; w : int option; h : int option }
type deal = { id : string; bidfloor : int option; at : int option; wseat : string list option }
type pmp = { private_auction : int option; deals : deal list option }

type imp = {
  id : string;
  bidfloor : int option;
  bidfloorcur : string option;
  dt : int option;
  qty : quantity option;
  video : video option;
  banner : banner option;
  pmp : pmp option;
}

type t = {
  id : string option;
  at : int option;
  tmax : int option;
  cur : string list option;
  bcat : string list option;
  badv : string list option;
  test : int option;
  dooh : dooh option;
  device : device option;
  imp : imp list option;
  source : source option;
}

let optional name to_value = Json.member name (Json.to_option to_value)
let optional_int name = optional name Json.to_int
let optional_string name = optional name Json.to_string
let strings = Json.to_list Json.to_string
let to_publisher json : publisher = { id = optional_string "id" (Json.to_members json) }

let to_dooh json : dooh =
  let members = Json.to_members json in
  {
    id = optional_string "id" members;
    name = optional_string "name" members;
    venuetype = optional "venuetype" strings members;
    publisher = optional "publisher" to_publisher members;
  }

let to_geo json =
  let members = Json.to_members json in
  {
    lat = optional_int "lat" members;
    lon = optional_int "lon" members;
    country = optional_string "country" members;
    city = optional_string "city" members;
  }

let to_device json : device =
  let members = Json.to_members json in
  { w = optional_int "w" members; h = optional_int "h" members; geo = optional "geo" to_geo members }

let to_supply_node json =
  let members = Json.to_members json in
  { asi = Json.member "asi" Json.to_string members; sid = Json.member "sid" Json.to_string members }

let to_supply_chain json = { nodes = Json.member "nodes" (Json.to_list to_supply_node) (Json.to_members json) }
let to_source json = { schain = optional "schain" to_supply_chain (Json.to_members json) }
let to_quantity json = { multiplier = Json.member "multiplier" Json.to_int (Json.to_members json) }

let to_video json : video =
  let members = Json.to_members json in
  {
    mimes = Json.member "mimes" strings members;
    minduration = optional_int "minduration" members;
    maxduration = optional_int "maxduration" members;
    w = optional_int "w" members;
    h = optional_int "h" members;
  }

let to_banner json : banner =
  let members = Json.to_members json in
  { mimes = Json.member "mimes" strings members; w = optional_int "w" members; h = optional_int "h" members }

let to_deal json : deal =
  let members = Json.to_members json in
  {
    id = Json.member "id" Json.to_string members;
    bidfloor = optional_int "bidfloor" members;
    at = optional_int "at" members;
    wseat = optional "wseat" strings members;
  }

let to_pmp json =
  let members = Json.to_members json in
  { private_auction = optional_int "private_auction" members; deals = optional "deals" (Json.to_list to_deal) members }

let to_imp json : imp =
  let members = Json.to_members json in
  {
    id = Json.member "id" Json.to_string members;
    bidfloor = optional_int "bidfloor" members;
    bidfloorcur = optional_string "bidfloorcur" members;
    dt = optional_int "dt" members;
    qty = optional "qty" to_quantity members;
    video = optional "video" to_video members;
    banner = optional "banner" to_banner members;
    pmp = optional "pmp" to_pmp members;
  }

let of_json json =
  let members = Json.to_members json in
  {
    id = optional_string "id" members;
    at = optional_int "at" members;
    tmax = optional_int "tmax" members;
    cur = optional "cur" strings members;
    bcat = optional "bcat" strings members;
    badv = optional "badv" strings members;
    test = optional_int "test" members;
    dooh = optional "dooh" to_dooh members;
    device = optional "device" to_device members;
    imp = optional "imp" (Json.to_list to_imp) members;
    source = optional "source" to_source members;
  }
