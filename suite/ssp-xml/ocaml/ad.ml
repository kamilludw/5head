type tracking = { event : string; url : string }
type media = { kind : string; streaming : bool; width : int; height : int; bitrate : int; source : string }

(** A wrapper's has trackings only. *)
type linear = { seconds : int; click_through : string; trackings : tracking list; media : media list }

type inline = { title : string; advertiser : string; price_cents : int }
type body = Wrapper of { next : string; may_follow : bool } | Inline of inline

type t = {
  id : string;
  system : string;
  errors : string list;
  impressions : string list;
  linear : linear;
  body : body;
}

let empty_linear = { seconds = 0; click_through = ""; trackings = []; media = [] }

(* Writing *)

let write_media xml file =
  let attributes =
    [
      ("delivery", if file.streaming then "streaming" else "progressive");
      ("type", file.kind);
      ("width", Int.to_string file.width);
      ("height", Int.to_string file.height);
      ("bitrate", Int.to_string file.bitrate);
    ]
  in
  Xml.write_url xml "MediaFile" file.source ~attributes

let write_linear xml { seconds; click_through; trackings; media } ~is_inline =
  let write_tracking { event; url } = Xml.write_url xml "Tracking" url ~attributes:[ ("event", event) ] in
  Xml.write_parent xml "Creatives" @@ fun () ->
  Xml.write_parent xml "Creative" @@ fun () ->
  Xml.write_parent xml "Linear" @@ fun () ->
  if is_inline then
    Xml.write_element xml "Duration"
      (Printf.sprintf "%02d:%02d:%02d" (seconds / 3600) (seconds / 60 mod 60) (seconds mod 60));
  Xml.write_parent xml "TrackingEvents" (fun () -> List.iter write_tracking trackings);
  if is_inline then begin
    Xml.write_parent xml "VideoClicks" (fun () -> Xml.write_url xml "ClickThrough" click_through);
    Xml.write_parent xml "MediaFiles" (fun () -> List.iter (write_media xml) media)
  end

let write_extensions xml =
  Xml.write_parent xml "Extensions" @@ fun () ->
  Xml.write_raw xml "<Extension type='notes'><!-- none of this is known --><Note priority='low' text='a > b'/>";
  Xml.write_raw xml "<Rules><Rule>1 &lt; 2</Rule><Rule/></Rules></Extension>"

let write_common xml ad =
  Xml.write_element xml "AdSystem" ad.system;
  List.iter (Xml.write_url xml "Error") ad.errors;
  List.iter (Xml.write_url xml "Impression") ad.impressions

let write_ad xml ad =
  Xml.write_raw xml (Printf.sprintf "<!-- <Ad> \"%s\" -->" ad.id);
  Xml.write_parent xml "Ad" ~attributes:[ ("id", ad.id) ] @@ fun () ->
  match ad.body with
  | Wrapper { next; may_follow } ->
      let attributes = [ ("followAdditionalWrappers", Bool.to_string may_follow) ] in
      Xml.write_parent xml "Wrapper" ~attributes @@ fun () ->
      write_common xml ad;
      Xml.write_url xml "VASTAdTagURI" next;
      write_linear xml ad.linear ~is_inline:false
  | Inline { title; advertiser; price_cents } ->
      Xml.write_parent xml "InLine" @@ fun () ->
      write_common xml ad;
      Xml.write_element xml "AdTitle" title;
      Xml.write_element xml "Advertiser" advertiser;
      let price = Printf.sprintf "%d.%02d" (price_cents / 100) (price_cents mod 100) in
      Xml.write_element xml "Pricing" price ~attributes:[ ("model", "CPM") ];
      write_linear xml ad.linear ~is_inline:true;
      write_extensions xml

(** Without an ad the document is an empty response. *)
let write_document ad style =
  let xml = Xml.make_writer style in
  Xml.write_parent xml "VAST" ~attributes:[ ("version", "4.2") ] (fun () -> Option.iter (write_ad xml) ad);
  Xml.contents xml

(* Reading *)

(** Hands every child of the open element to [read] with what has been read before it. *)
let rec fold_children reader read result =
  match Xml.next_child reader with None -> result | Some tag -> fold_children reader read (read result tag)

let skip reader result =
  Xml.skip reader;
  result

let to_whole reader digits =
  match int_of_string_opt digits with
  | Some number when String.for_all Char.Ascii.is_digit digits -> number
  | _ -> Xml.fail reader Value

let read_price reader =
  match String.split_on_char '.' (Xml.read_text reader) with
  | [ whole; cents ] when String.length cents = 2 -> (to_whole reader whole * 100) + to_whole reader cents
  | _ -> Xml.fail reader Value

let read_duration reader =
  match String.split_on_char ':' (Xml.read_text reader) with
  | [ hours; minutes; seconds ] ->
      (((to_whole reader hours * 60) + to_whole reader minutes) * 60) + to_whole reader seconds
  | _ -> Xml.fail reader Value

let read_media reader tag =
  let attribute = Xml.attribute reader tag in
  let whole name = to_whole reader (attribute name) in
  let kind = attribute "type" in
  let streaming = String.equal (attribute "delivery") "streaming" in
  let width = whole "width" in
  let height = whole "height" in
  let bitrate = whole "bitrate" in
  { kind; streaming; width; height; bitrate; source = Xml.read_text reader }

(** Reads the rest of the open element, and what is in the containers below it. The lists are built from their ends. *)
let rec read_linear reader linear =
  let read linear (tag : Xml.tag) =
    match tag.name with
    | "Creative" | "Linear" | "TrackingEvents" | "VideoClicks" | "MediaFiles" -> read_linear reader linear
    | "Duration" -> { linear with seconds = read_duration reader }
    | "ClickThrough" -> { linear with click_through = Xml.read_text reader }
    | "Tracking" ->
        let event = Xml.attribute reader tag "event" in
        { linear with trackings = { event; url = Xml.read_text reader } :: linear.trackings }
    | "MediaFile" -> { linear with media = read_media reader tag :: linear.media }
    | _ -> skip reader linear
  in
  fold_children reader read linear

let read_body reader id body =
  let read ad (tag : Xml.tag) =
    match (tag.name, ad.body) with
    | "AdSystem", _ -> { ad with system = Xml.read_text reader }
    | "Error", _ -> { ad with errors = Xml.read_text reader :: ad.errors }
    | "Impression", _ -> { ad with impressions = Xml.read_text reader :: ad.impressions }
    | "Creatives", _ -> { ad with linear = read_linear reader ad.linear }
    | "VASTAdTagURI", Wrapper wrapper -> { ad with body = Wrapper { wrapper with next = Xml.read_text reader } }
    | "AdTitle", Inline inline -> { ad with body = Inline { inline with title = Xml.read_text reader } }
    | "Advertiser", Inline inline -> { ad with body = Inline { inline with advertiser = Xml.read_text reader } }
    | "Pricing", Inline inline -> { ad with body = Inline { inline with price_cents = read_price reader } }
    | _ -> skip reader ad
  in
  let ad = fold_children reader read { id; system = ""; errors = []; impressions = []; linear = empty_linear; body } in
  let { trackings; media; _ } = ad.linear in
  {
    ad with
    errors = List.rev ad.errors;
    impressions = List.rev ad.impressions;
    linear = { ad.linear with trackings = List.rev trackings; media = List.rev media };
  }

let read_ad reader id =
  let read ad (tag : Xml.tag) =
    match tag.name with
    | "Wrapper" ->
        let may_follow = String.equal (Xml.attribute reader tag "followAdditionalWrappers") "true" in
        Some (read_body reader id (Wrapper { next = ""; may_follow }))
    | "InLine" -> Some (read_body reader id (Inline { title = ""; advertiser = ""; price_cents = 0 }))
    | _ -> skip reader ad
  in
  fold_children reader read None

(** [None] if there is no ad. *)
let read_document text =
  let reader = Xml.make_reader text in
  let read_child ad (tag : Xml.tag) =
    match tag.name with "Ad" -> read_ad reader (Xml.attribute reader tag "id") | _ -> skip reader ad
  in
  fold_children reader (fun ad _root -> fold_children reader read_child ad) None
