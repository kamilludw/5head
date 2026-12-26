module Entries = Hashtbl.Make (String)

type entry = { value : string; version : int }

let entries = Entries.create 1024
let mutex = Mutex.create ()
let find key = Mutex.protect mutex (fun () -> Entries.find_opt entries key)

(** Returns the new version. *)
let write key value =
  Mutex.protect mutex @@ fun () ->
  let version = match Entries.find_opt entries key with Some entry -> entry.version + 1 | None -> 1 in
  Entries.replace entries key { value; version };
  version

let value_of_json = function
  | `Assoc fields -> ( match List.assoc_opt "value" fields with Some (`String value) -> Some value | _ -> None)
  | _ -> None

let handle (request : Web.request) =
  match (request.meth, request.path) with
  | `GET, [ "kv"; key ] -> (
      match find key with
      | Some { value; version } ->
          Web.json request `OK (`Assoc [ ("key", `String key); ("value", `String value); ("version", `Int version) ])
      | None -> Web.not_found request)
  | `PUT, [ "kv"; key ] -> (
      match Web.read_json request value_of_json with
      | Some value -> Web.json request `OK (`Assoc [ ("key", `String key); ("version", `Int (write key value)) ])
      | None -> Web.bad_request request)
  | _ -> Web.fallback request

let () = Web.serve (fun ~sw:_ _env -> handle)
