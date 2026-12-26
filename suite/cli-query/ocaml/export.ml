(* The export as typed records. *)

type status = Draft | Confirmed | Live | Cancelled
type place = { country : string; city : string; lat : float; lon : float }
type size = { width : int; height : int }

type booking = {
  campaign : string;
  advertiser : string;
  status : status;
  from : string;
  until : string;
  share : float;
  cpm_cents : int;
}

type screen = {
  code : string;
  name : string;
  place : place;
  venue : string;
  size : size;
  floor_cents : int;
  weekly_impressions : int;
  closed_until : string option;
  tags : string list;
  bookings : booking list;
}

type t = { network : string; exported_at : string; screens : screen list }

(** Where a value is wrong, outermost name first, and what it should have been. *)
exception Invalid of string list * string

let expected what = raise (Invalid ([], what))
let inside name decode json = try decode json with Invalid (path, what) -> raise (Invalid (name :: path, what))
let text = function `String text -> text | _ -> expected "a text"
let whole = function `Int n when n >= 0 -> n | _ -> expected "a whole number from 0"
let number = function `Float x -> x | `Int n -> Float.of_int n | _ -> expected "a number"
let optional decode = function `Null -> None | json -> Some (decode json)
let list decode = function `List items -> List.mapi (fun i -> inside (string_of_int i) decode) items | _ -> expected "a list"

(** One that is missing counts as null. *)
let field name decode = function
  | `Assoc members ->
      let value = List.find_map (fun (key, value) -> if String.equal key name then Some value else None) members in
      inside name decode (Option.value value ~default:`Null)
  | _ -> expected "an object"

let status json =
  match text json with
  | "draft" -> Draft
  | "confirmed" -> Confirmed
  | "live" -> Live
  | "cancelled" -> Cancelled
  | _ -> expected "draft, confirmed, live or cancelled"

let place json =
  {
    country = field "country" text json;
    city = field "city" text json;
    lat = field "lat" number json;
    lon = field "lon" number json;
  }

let size json = { width = field "width" whole json; height = field "height" whole json }

let booking json =
  {
    campaign = field "campaign" text json;
    advertiser = field "advertiser" text json;
    status = field "status" status json;
    from = field "from" text json;
    until = field "to" text json;
    share = field "share" number json;
    cpm_cents = field "cpmCents" whole json;
  }

let screen json =
  {
    code = field "code" text json;
    name = field "name" text json;
    place = field "place" place json;
    venue = field "venue" text json;
    size = field "size" size json;
    floor_cents = field "floorCents" whole json;
    weekly_impressions = field "weeklyImpressions" whole json;
    closed_until = field "closedUntil" (optional text) json;
    tags = field "tags" (list text) json;
    bookings = field "bookings" (list booking) json;
  }

(** Fails with the place of the first value that has the wrong type. *)
let of_json json =
  try
    {
      network = field "network" text json;
      exported_at = field "exportedAt" text json;
      screens = field "screens" (list screen) json;
    }
  with Invalid (path, what) -> failwith (Printf.sprintf "%s: expected %s" (String.concat "." path) what)
