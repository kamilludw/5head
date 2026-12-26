type colour = { r : int; g : int; b : int; a : int }
type rounded_rect = { x : int; y : int; width : int; height : int; radius : int }

(** RGBA, row by row. *)
type canvas = { columns : int; rows : int; pixels : Bytes.t }

let make_canvas columns rows = { columns; rows; pixels = Bytes.make (columns * rows * 4) '\000' }

let circle centre_x centre_y radius =
  { x = centre_x - radius; y = centre_y - radius; width = 2 * radius; height = 2 * radius; radius }

(** How many pixels the rounded corners take from either end of a row. *)
let corner_inset { height; radius; _ } row =
  (* Twice the distance between the centres of the row and of the corner's circle. *)
  let distance = Int.max ((2 * (radius - row)) - 1) ((2 * (row - height + radius)) + 1) in
  if distance < 0 then 0
  else
    let chord = Float.sqrt (Float.of_int ((4 * radius * radius) - (distance * distance))) in
    Float.to_int (Float.ceil (Float.of_int radius -. (chord /. 2.) -. 0.5))

(** [x / 255] rounded to the nearest integer, for the products of two bytes. *)
let over_255 x = (x + 128 + ((x + 128) asr 8)) asr 8

let blend pixels offset colour alpha =
  let mix channel over =
    let under = Bytes.get_uint8 pixels (offset + channel) in
    Bytes.set_uint8 pixels (offset + channel) (over_255 ((over * alpha) + (under * (255 - alpha))))
  in
  mix 0 colour.r;
  mix 1 colour.g;
  mix 2 colour.b

let fill_gradient canvas from upto dx dy =
  let length = (canvas.columns * dx) + (canvas.rows * dy) in
  let step_x = (dx lsl 24) / length in
  let step_y = (dy lsl 24) / length in
  for y = 0 to canvas.rows - 1 do
    for x = 0 to canvas.columns - 1 do
      let t = ((x * step_x) + (y * step_y)) asr 8 in
      let offset = ((y * canvas.columns) + x) * 4 in
      let set channel from upto = Bytes.set_uint8 canvas.pixels (offset + channel) (from + (((upto - from) * t) asr 16)) in
      set 0 from.r upto.r;
      set 1 from.g upto.g;
      set 2 from.b upto.b;
      Bytes.set_uint8 canvas.pixels (offset + 3) 255
    done
  done

let fill_span canvas y from until colour =
  if y >= 0 && y < canvas.rows then
    for x = Int.max from 0 to Int.min until canvas.columns - 1 do
      blend canvas.pixels (((y * canvas.columns) + x) * 4) colour colour.a
    done

let fill_rect canvas rect colour =
  for row = 0 to rect.height - 1 do
    let inset = corner_inset rect row in
    fill_span canvas (rect.y + row) (rect.x + inset) (rect.x + rect.width - inset) colour
  done

let draw_glyph canvas left top scale colour rows =
  List.iteri
    (fun row bits ->
      for column = 0 to 4 do
        if (bits lsr (4 - column)) land 1 = 1 then
          let from = left + (column * scale) in
          for line = 0 to scale - 1 do
            fill_span canvas (top + (row * scale) + line) from (from + scale) colour
          done
      done)
    rows

let draw_text canvas x y scale text colour =
  let rec draw at left =
    if at < String.length text then begin
      let character = String.get_utf_8_uchar text at in
      draw_glyph canvas left y scale colour (Font.glyph (Uchar.utf_decode_uchar character));
      draw (at + Uchar.utf_decode_length character) (left + (6 * scale))
    end
  in
  draw 0 x

let blur_rows source target width radius =
  let reciprocal = 65_536 / ((2 * radius) + 1) in
  for row = 0 to (Bytes.length source / width) - 1 do
    let start = row * width in
    let sum = ref 0 in
    for x = 0 to radius - 1 do
      sum := !sum + Bytes.get_uint8 source (start + x)
    done;
    for x = 0 to width - 1 do
      if x + radius < width then sum := !sum + Bytes.get_uint8 source (start + x + radius);
      if x > radius then sum := !sum - Bytes.get_uint8 source (start + x - radius - 1);
      Bytes.set_uint8 target (start + x) (((!sum * reciprocal) + 32_768) asr 16)
    done
  done

(** Keeps one running sum per column, so that memory is read row by row. *)
let blur_columns source target width radius =
  let reciprocal = 65_536 / ((2 * radius) + 1) in
  let height = Bytes.length source / width in
  let sums = Array.make width 0 in
  let change x delta = sums.(x) <- sums.(x) + delta in
  for y = 0 to radius - 1 do
    for x = 0 to width - 1 do
      change x (Bytes.get_uint8 source ((y * width) + x))
    done
  done;
  for y = 0 to height - 1 do
    for x = 0 to width - 1 do
      if y + radius < height then change x (Bytes.get_uint8 source (((y + radius) * width) + x));
      if y > radius then change x (-Bytes.get_uint8 source (((y - radius - 1) * width) + x));
      Bytes.set_uint8 target ((y * width) + x) (((sums.(x) * reciprocal) + 32_768) asr 16)
    done
  done

let blurred_mask rect blur margin =
  let width = rect.width + (2 * margin) in
  let height = rect.height + (2 * margin) in
  let mask = Bytes.make (width * height) '\000' in
  for row = 0 to rect.height - 1 do
    let inset = corner_inset rect row in
    Bytes.fill mask (((row + margin) * width) + margin + inset) (rect.width - (2 * inset)) '\255'
  done;
  let rows_done = Bytes.create (width * height) in
  for _ = 1 to 2 do
    blur_rows mask rows_done width blur;
    blur_columns rows_done mask width blur
  done;
  mask

let drop_shadow canvas rect blur colour =
  let margin = 2 * blur in
  let mask = blurred_mask rect blur margin in
  let width = rect.width + (2 * margin) in
  let height = rect.height + (2 * margin) in
  let left = rect.x - margin in
  let top = rect.y - margin in
  for y = Int.max top 0 to Int.min (top + height) canvas.rows - 1 do
    for x = Int.max left 0 to Int.min (left + width) canvas.columns - 1 do
      let coverage = Bytes.get_uint8 mask (((y - top) * width) + x - left) in
      blend canvas.pixels (((y * canvas.columns) + x) * 4) colour (over_255 (coverage * colour.a))
    done
  done

(** Between the pixel at [at] and the one to its right, times 256. *)
let mix_across pixels at weight = (Bytes.get_uint8 pixels at * (256 - weight)) + (Bytes.get_uint8 pixels (at + 4) * weight)

(** The new size must be smaller than the canvas in both directions. *)
let shrink { columns; rows; pixels } new_columns new_rows =
  let out = make_canvas new_columns new_rows in
  let stride = columns * 4 in
  let step_x = (columns lsl 16) / new_columns in
  let step_y = (rows lsl 16) / new_rows in
  for y = 0 to new_rows - 1 do
    let source_y = (y * step_y) + ((step_y - 65_536) asr 1) in
    let weight_y = (source_y asr 8) land 255 in
    let row = (source_y asr 16) * stride in
    for x = 0 to new_columns - 1 do
      let source_x = (x * step_x) + ((step_x - 65_536) asr 1) in
      let weight_x = (source_x asr 8) land 255 in
      let at = row + ((source_x asr 16) * 4) in
      let offset = ((y * new_columns) + x) * 4 in
      for channel = 0 to 3 do
        let above = mix_across pixels (at + channel) weight_x in
        let below = mix_across pixels (at + stride + channel) weight_x in
        let mixed = (above * (256 - weight_y)) + (below * weight_y) in
        Bytes.set_uint8 out.pixels (offset + channel) ((mixed + 32_768) asr 16)
      done
    done
  done;
  out

(** The image as PNG stores it before compression: each row after a byte that says it is not filtered. *)
let scanlines { columns; rows; pixels } =
  let stride = columns * 4 in
  let lines = Bytes.make ((stride + 1) * rows) '\000' in
  for row = 0 to rows - 1 do
    Bytes.blit pixels (row * stride) lines ((row * (stride + 1)) + 1) stride
  done;
  lines

let adler32 bytes line_length =
  let a = ref 1 in
  let b = ref 0 in
  for line = 0 to (Bytes.length bytes / line_length) - 1 do
    for k = 0 to line_length - 1 do
      a := !a + Bytes.get_uint8 bytes ((line * line_length) + k);
      b := !b + !a
    done;
    a := !a mod 65_521;
    b := !b mod 65_521
  done;
  (!b lsl 16) lor !a

let crc_table =
  let rec divide c bits =
    if bits = 0 then c else divide (if c land 1 = 1 then 0xedb88320 lxor (c lsr 1) else c lsr 1) (bits - 1)
  in
  Array.init 256 (fun n -> divide n 8)

let crc32 bytes =
  let update crc value = crc_table.(crc lxor Char.code value land 255) lxor (crc lsr 8) in
  Bytes.fold_left update 0xffffffff bytes lxor 0xffffffff
