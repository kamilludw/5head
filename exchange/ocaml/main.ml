let variable name =
  match Sys.getenv_opt name with None | Some "" -> None | Some value -> Some value

let required name = match variable name with Some value -> value | None -> failwith (name ^ " is not set")
let number name default = Option.fold ~none:default ~some:int_of_string (variable name)

let () =
  let url = Uri.of_string (required "DATABASE_URL") and secret = required "AUTH_SECRET" in
  let pool_size = number "POOL_SIZE" 16 in
  Http.serve ~port:(number "PORT" 8080) @@ fun ~sw env ->
  App.handle { db = Database.connect ~sw (env :> Caqti_eio.stdenv) url pool_size; secret }
