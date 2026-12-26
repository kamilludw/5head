let vocabulary_size = 100_000

let syllables =
  [| "ba"; "con"; "de"; "el"; "fi"; "gra"; "ho"; "in"; "ju"; "ker"; "lo"; "men"; "na"; "or"; "pla"; "que"; "ri"; "sta";
     "tion"; "un"; "ver"; "wi"; "yo"; "zen" |]

let draw_word rng =
  let count = 1 + Rng.below rng 4 in
  String.concat "" (List.init count (fun _ -> syllables.(Rng.below rng (Array.length syllables))))

(** A text of at least so many bytes. *)
let make rng bytes =
  let vocabulary = Array.init vocabulary_size (fun _ -> draw_word rng) in
  let text = Buffer.create (bytes + 100) in
  let rec write ~starts_sentence =
    if Buffer.length text < bytes then (
      let u = Rng.float rng in
      let word = vocabulary.(Float.to_int (u *. u *. u *. Float.of_int vocabulary_size)) in
      let is_capital = starts_sentence || Rng.below rng 20 = 0 in
      Buffer.add_string text (if is_capital then String.capitalize_ascii word else word);
      let next = Rng.below rng 16 in
      Buffer.add_string text
        (match next with
        | 0 -> ", "
        | 1 -> ". "
        | 2 -> "-"
        | 3 -> "\n"
        | 4 -> Printf.sprintf " %d " (Rng.below rng 1000)
        | _ -> " ");
      write ~starts_sentence:(next = 1))
  in
  write ~starts_sentence:true;
  Buffer.contents text
