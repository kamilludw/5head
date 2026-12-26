let puzzle_count = 300
let solves = 1500

(** The numbers from [first] on, in an order of their own. *)
let draw_numbers rng ~first count =
  let numbers = Array.init count (fun n -> first + n) in
  Array.shuffle ~rand:(Rng.below rng) numbers;
  numbers

let make_puzzle rng =
  let seeds = Bytes.make Board.cell_count '\000' in
  let fill_box unit = Array.iter2 (Bytes.set_uint8 seeds) Board.cells_of.(unit) (draw_numbers rng ~first:1 9) in
  List.iter fill_box [ 18; 22; 26 ];
  let puzzle = Bytes.copy (Search.first_solution (Search.run seeds ~limit:1)) in
  let clear cell =
    let digit = Bytes.get puzzle cell in
    Bytes.set puzzle cell '\000';
    if Search.solution_count (Search.run puzzle ~limit:2) = 2 then Bytes.set puzzle cell digit
  in
  Array.iter clear (draw_numbers rng ~first:0 Board.cell_count);
  puzzle

(** An order of the rows, or columns, that keeps those of a box together. *)
let draw_order rng =
  let lines_of band = Array.map (fun line -> (band * 3) + line) (draw_numbers rng ~first:0 3) in
  Array.concat (Array.to_list (Array.map lines_of (draw_numbers rng ~first:0 3)))

(** The same puzzle to a mathematician, another one to the solver. *)
let disguise rng puzzle =
  let is_transposed = Rng.below rng 2 = 1 in
  let rows = draw_order rng in
  let columns = draw_order rng in
  let digits = draw_numbers rng ~first:1 9 in
  Bytes.init Board.cell_count (fun cell ->
      let row = rows.(cell / 9) in
      let column = columns.(cell mod 9) in
      let digit = Bytes.get_uint8 puzzle (if is_transposed then (column * 9) + row else (row * 9) + column) in
      Char.chr (if digit = 0 then 0 else digits.(digit - 1)))

let () =
  let setup_rng = Rng.create 1 in
  let puzzles = Array.init puzzle_count (fun _ -> make_puzzle setup_rng) in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      for _ = 1 to solves do
        let puzzle = puzzles.(Rng.below rng puzzle_count) in
        let search = Search.run (disguise rng puzzle) ~limit:2 in
        Hash.add hash search.guesses;
        Hash.add hash (Search.solution_count search);
        Bytes.iter (fun digit -> Hash.add hash (Char.code digit)) (Search.first_solution search)
      done;
      Hash.value hash)
