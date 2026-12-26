open Wire

type deal = { mutable id : string; mutable price : float; mutable balance_micros : int }

type spot = {
  mutable id : int;
  mutable floor : float;
  mutable impressions : float;
  mutable durations_ms : int list;
  mutable deals : deal list;
}

type screen = {
  mutable code : string;
  mutable place : string;
  mutable lat_micro : int;
  mutable lon_micro : int;
  mutable width : int;
  mutable height : int;
  mutable token : bytes;
}

type t = {
  mutable id : string;
  mutable received_us : int;
  mutable test : bool;
  mutable screen : screen;
  mutable spots : spot list;
  mutable blocked_categories : int list;
  mutable blocked_domains : string list;
}

(** What the reader does not know yet. *)
type trace = { session : int; shard : int; origin : string }

(* --- Writing *)

let write_screen w screen =
  Writer.text w 1 screen.code;
  Writer.text w 2 screen.place;
  Writer.signed w 3 screen.lat_micro;
  Writer.signed w 4 screen.lon_micro;
  Writer.int w 5 screen.width;
  Writer.int w 6 screen.height;
  Writer.blob w 7 screen.token

let write_deal w (deal : deal) =
  Writer.text w 1 deal.id;
  Writer.double w 2 deal.price;
  Writer.signed w 3 deal.balance_micros

let write_spot w (spot : spot) =
  Writer.int w 1 spot.id;
  Writer.double w 2 spot.floor;
  Writer.double w 3 spot.impressions;
  Writer.packed w 4 spot.durations_ms;
  List.iter (Writer.nested w 5 write_deal) spot.deals

let encode request trace =
  let w = Writer.create () in
  Writer.text w 1 request.id;
  Writer.int w 2 request.received_us;
  Writer.bool w 3 request.test;
  Writer.nested w 4 write_screen request.screen;
  List.iter (Writer.nested w 5 write_spot) request.spots;
  Writer.packed w 6 request.blocked_categories;
  List.iter (Writer.text_element w 7) request.blocked_domains;
  Writer.int w 16 trace.session;
  Writer.fixed32 w 17 trace.shard;
  Writer.text w 18 trace.origin;
  w

(* --- Reading: lists grow at the front and are turned round at the end *)

let empty_screen () =
  { code = ""; place = ""; lat_micro = 0; lon_micro = 0; width = 0; height = 0; token = Bytes.empty }

let read_screen r =
  let screen = empty_screen () in
  Reader.fields r (fun field kind ->
      match (field, kind) with
      | 1, Nested -> screen.code <- Reader.text r
      | 2, Nested -> screen.place <- Reader.text r
      | 3, Varint -> screen.lat_micro <- Reader.signed r
      | 4, Varint -> screen.lon_micro <- Reader.signed r
      | 5, Varint -> screen.width <- Reader.varint r
      | 6, Varint -> screen.height <- Reader.varint r
      | 7, Nested -> screen.token <- Reader.blob r
      | _ -> Reader.skip r kind);
  screen

let read_deal r =
  let deal : deal = { id = ""; price = 0.; balance_micros = 0 } in
  Reader.fields r (fun field kind ->
      match (field, kind) with
      | 1, Nested -> deal.id <- Reader.text r
      | 2, Fixed64 -> deal.price <- Reader.double r
      | 3, Varint -> deal.balance_micros <- Reader.signed r
      | _ -> Reader.skip r kind);
  deal

let read_spot r =
  let spot : spot = { id = 0; floor = 0.; impressions = 0.; durations_ms = []; deals = [] } in
  Reader.fields r (fun field kind ->
      match (field, kind) with
      | 1, Varint -> spot.id <- Reader.varint r
      | 2, Fixed64 -> spot.floor <- Reader.double r
      | 3, Fixed64 -> spot.impressions <- Reader.double r
      | 4, Nested -> spot.durations_ms <- Reader.packed r spot.durations_ms
      | 5, Nested -> spot.deals <- read_deal (Reader.nested r) :: spot.deals
      | _ -> Reader.skip r kind);
  spot.durations_ms <- List.rev spot.durations_ms;
  spot.deals <- List.rev spot.deals;
  spot

(** Raises [Wire.Fault] at the first fault. *)
let decode bytes size =
  let r = Reader.create bytes size in
  let request =
    {
      id = "";
      received_us = 0;
      test = false;
      screen = empty_screen ();
      spots = [];
      blocked_categories = [];
      blocked_domains = [];
    }
  in
  Reader.fields r (fun field kind ->
      match (field, kind) with
      | 1, Nested -> request.id <- Reader.text r
      | 2, Varint -> request.received_us <- Reader.varint r
      | 3, Varint -> request.test <- Reader.bool r
      | 4, Nested -> request.screen <- read_screen (Reader.nested r)
      | 5, Nested -> request.spots <- read_spot (Reader.nested r) :: request.spots
      | 6, Nested -> request.blocked_categories <- Reader.packed r request.blocked_categories
      | 7, Nested -> request.blocked_domains <- Reader.text r :: request.blocked_domains
      | _ -> Reader.skip r kind);
  request.spots <- List.rev request.spots;
  request.blocked_categories <- List.rev request.blocked_categories;
  request.blocked_domains <- List.rev request.blocked_domains;
  request
