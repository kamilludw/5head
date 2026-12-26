#!/bin/sh
# Builds the named services, of exchange, bid, push and tiny, in OCaml. Runs inside the 5head image.
set -e
for service; do
  case $service in
    exchange) sources=/repo/exchange/ocaml out=/repo/out/exchange packages=caqti-driver-postgresql,caqti-eio.unix,digestif.c ;;
    *) sources="/repo/servers/http/ocaml /repo/servers/$service/ocaml" out=/repo/out/servers/$service packages=digestif.c,httpun-ws ;;
  esac
  if grep -rnE 'unsafe|Obj\.|external |\[@+(inline|unrolled|specialise|local|unboxed|tail_mod_cons)|Gc\.' $sources; then exit 1; fi
  tmp=/tmp/ocaml/$service
  rm -rf $tmp
  mkdir -p $tmp $out
  cp $(find $sources -name '*.ml') $tmp
  cd $tmp
  ocamlfind ocamlopt -w +a-4-9-40-41-42-44-45-70 -warn-error +a -package eio_main,gluten,httpun,uri,yojson,$packages -linkpkg \
    $(ocamlfind ocamldep -sort *.ml) -o main
  cp main $out/ocaml
done
