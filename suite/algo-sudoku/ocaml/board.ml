let cell_count = 81
let unit_count = 27
let all_digits = 0b1_1111_1111

(** The three units of a cell: rows are 0-8, columns 9-17, boxes 18-26. *)
type units = { row : int; column : int; box : int }

let units_of =
  Array.init cell_count (fun cell ->
      let row = cell / 9 in
      let column = cell mod 9 in
      { row; column = 9 + column; box = 18 + (row / 3 * 3) + (column / 3) })

(** The cells of each unit, ascending. *)
let cells_of =
  let is_in unit cell =
    let { row; column; box } = units_of.(cell) in
    row = unit || column = unit || box = unit
  in
  Array.init unit_count (fun unit -> Array.of_list (List.filter (is_in unit) (List.init cell_count Fun.id)))

type t = {
  digits : Bytes.t;  (** A digit for each cell, row by row; 0 is open. *)
  used : int array;  (** For each unit the digits it has; bit [d - 1] is digit [d]. *)
  mutable open_cells : int;
}

let copy board = { board with digits = Bytes.copy board.digits; used = Array.copy board.used }
let is_open board cell = Bytes.get_uint8 board.digits cell = 0
let rec count_digits mask = if mask = 0 then 0 else 1 + count_digits (mask land (mask - 1))
let is_single mask = mask <> 0 && mask land (mask - 1) = 0

(** Of a mask with one bit. *)
let rec digit_of bit = if bit = 1 then 1 else 1 + digit_of (bit lsr 1)

(** [bit] is the digit as a mask. *)
let place board cell bit =
  let { row; column; box } = units_of.(cell) in
  Bytes.set_uint8 board.digits cell (digit_of bit);
  board.used.(row) <- board.used.(row) lor bit;
  board.used.(column) <- board.used.(column) lor bit;
  board.used.(box) <- board.used.(box) lor bit;
  board.open_cells <- board.open_cells - 1

let of_digits digits =
  let board = { digits = Bytes.make cell_count '\000'; used = Array.make unit_count 0; open_cells = cell_count } in
  for cell = 0 to cell_count - 1 do
    let digit = Bytes.get_uint8 digits cell in
    if digit <> 0 then place board cell (1 lsl (digit - 1))
  done;
  board

(** The digits that may go in an open cell. *)
let candidates board cell =
  let { row; column; box } = units_of.(cell) in
  all_digits land lnot (board.used.(row) lor board.used.(column) lor board.used.(box))

let place_naked_singles board =
  let rec go cell =
    if cell = cell_count then true
    else if not (is_open board cell) then go (cell + 1)
    else
      let mask = candidates board cell in
      if is_single mask then place board cell mask;
      mask <> 0 && go (cell + 1)
  in
  go 0

let place_hidden_singles_in board unit =
  let cells = cells_of.(unit) in
  let once = ref 0 in
  let twice = ref 0 in
  for n = 0 to 8 do
    if is_open board cells.(n) then (
      let mask = candidates board cells.(n) in
      twice := !twice lor (!once land mask);
      once := !once lor mask)
  done;
  let hidden = !once land lnot !twice in
  let rec place_from n =
    if n = 9 then true
    else if not (is_open board cells.(n)) then place_from (n + 1)
    else
      let mask = candidates board cells.(n) land hidden in
      if is_single mask then place board cells.(n) mask;
      (mask = 0 || is_single mask) && place_from (n + 1)
  in
  !once lor board.used.(unit) = all_digits && (hidden = 0 || place_from 0)

let place_hidden_singles board =
  let rec go unit = unit = unit_count || (place_hidden_singles_in board unit && go (unit + 1)) in
  go 0

(** Places what follows from the rules; false if that leads nowhere. *)
let rec propagate board =
  let before = board.open_cells in
  place_naked_singles board && place_hidden_singles board && (board.open_cells = before || propagate board)

(** The open cell with the fewest candidates; the first of equals. *)
let tightest_cell board =
  let rec go cell best fewest =
    if cell = cell_count then best
    else if not (is_open board cell) then go (cell + 1) best fewest
    else
      let count = count_digits (candidates board cell) in
      if count < fewest then go (cell + 1) (Some cell) count else go (cell + 1) best fewest
  in
  go 0 None Int.max_int
