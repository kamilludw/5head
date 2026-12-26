let () =
  if Array.length Sys.argv < 2 then begin
    prerr_endline "usage: cli-hello <name>";
    exit 1
  end;
  Printf.printf "hello %s\n" Sys.argv.(1)
