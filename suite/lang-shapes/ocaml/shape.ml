(* Eight classes behind one interface. *)

type kind = Rectangle | Circle | Ellipse | Triangle | Ring | Capsule | Rounded_rectangle | Polygon
type point = { mutable x : float; mutable y : float }
type bounds = { min_x : float; min_y : float; max_x : float; max_y : float }

class type shape = object
  method kind : kind
  method area : float
  method bounds : bounds

  method contains : float -> float -> bool
  (** The edge counts as inside, except for the polygon. *)

  method move_by : float -> float -> unit
end

let move point dx dy =
  point.x <- point.x +. dx;
  point.y <- point.y +. dy

(** [a *. b +. c *. d]. Every product has a name, or the compiler would fuse it with the addition. *)
let dot a b c d =
  let first = a *. b in
  let second = c *. d in
  first +. second

let square_sum a b = dot a a b b

let bounds_around centre radius_x radius_y =
  { min_x = centre.x -. radius_x; min_y = centre.y -. radius_y; max_x = centre.x +. radius_x; max_y = centre.y +. radius_y }

let bounds_from corner width height =
  { min_x = corner.x; min_y = corner.y; max_x = corner.x +. width; max_y = corner.y +. height }

let overlaps a b = a.min_x <= b.max_x && a.max_x >= b.min_x && a.min_y <= b.max_y && a.max_y >= b.min_y

(** [corner] is the least one. *)
class rectangle corner width height : shape =
  object
    method kind = Rectangle
    method area = width *. height
    method bounds = bounds_from corner width height
    method contains x y = x >= corner.x && x <= corner.x +. width && y >= corner.y && y <= corner.y +. height
    method move_by dx dy = move corner dx dy
  end

class circle centre radius : shape =
  object
    method kind = Circle
    method area = Maths.pi *. radius *. radius
    method bounds = bounds_around centre radius radius

    method contains x y =
      let limit = radius *. radius in
      square_sum (x -. centre.x) (y -. centre.y) <= limit

    method move_by dx dy = move centre dx dy
  end

class ellipse centre radius_x radius_y : shape =
  object
    method kind = Ellipse
    method area = Maths.pi *. radius_x *. radius_y
    method bounds = bounds_around centre radius_x radius_y
    method contains x y = square_sum ((x -. centre.x) /. radius_x) ((y -. centre.y) /. radius_y) <= 1.
    method move_by dx dy = move centre dx dy
  end

(** Twice the signed area of the triangle a, b, (x, y). *)
let cross a b x y =
  let one = (b.x -. a.x) *. (y -. a.y) in
  let other = (b.y -. a.y) *. (x -. a.x) in
  one -. other

class triangle a b c : shape =
  object
    method kind = Triangle
    method area = Float.abs (cross a b c.x c.y) /. 2.

    method bounds =
      {
        min_x = Float.min (Float.min a.x b.x) c.x;
        min_y = Float.min (Float.min a.y b.y) c.y;
        max_x = Float.max (Float.max a.x b.x) c.x;
        max_y = Float.max (Float.max a.y b.y) c.y;
      }

    method contains x y =
      let ab = cross a b x y in
      let bc = cross b c x y in
      let ca = cross c a x y in
      (ab >= 0. && bc >= 0. && ca >= 0.) || (ab <= 0. && bc <= 0. && ca <= 0.)

    method move_by dx dy =
      move a dx dy;
      move b dx dy;
      move c dx dy
  end

class ring centre outer inner : shape =
  object
    method kind = Ring

    method area =
      let outer_square = outer *. outer in
      let inner_square = inner *. inner in
      Maths.pi *. (outer_square -. inner_square)

    method bounds = bounds_around centre outer outer

    method contains x y =
      let square = square_sum (x -. centre.x) (y -. centre.y) in
      let farthest = outer *. outer in
      let nearest = inner *. inner in
      square <= farthest && square >= nearest

    method move_by dx dy = move centre dx dy
  end

(** [along] leads from one end of the segment to the other and is never negative. *)
class capsule start along radius : shape =
  object
    method kind = Capsule

    method area =
      let ends = Maths.pi *. radius *. radius in
      let sides = 2. *. radius *. Float.sqrt (square_sum along.x along.y) in
      ends +. sides

    method bounds =
      {
        min_x = start.x -. radius;
        min_y = start.y -. radius;
        max_x = start.x +. along.x +. radius;
        max_y = start.y +. along.y +. radius;
      }

    method contains x y =
      let dx = x -. start.x in
      let dy = y -. start.y in
      let t = dot dx along.x dy along.y /. square_sum along.x along.y in
      let nearest = Float.min (Float.max t 0.) 1. in
      let nearest_x = nearest *. along.x in
      let nearest_y = nearest *. along.y in
      let limit = radius *. radius in
      square_sum (dx -. nearest_x) (dy -. nearest_y) <= limit

    method move_by dx dy = move start dx dy
  end

class rounded_rectangle corner width height radius : shape =
  object
    method kind = Rounded_rectangle

    method area =
      let full = width *. height in
      let missing = (4. -. Maths.pi) *. radius *. radius in
      full -. missing

    method bounds = bounds_from corner width height

    (** Within [radius] of the rectangle that the centres of the four corner circles span. *)
    method contains x y =
      let dx = Float.max (Float.max (corner.x +. radius -. x) 0.) (x -. (corner.x +. width -. radius)) in
      let dy = Float.max (Float.max (corner.y +. radius -. y) 0.) (y -. (corner.y +. height -. radius)) in
      let limit = radius *. radius in
      square_sum dx dy <= limit

    method move_by dx dy = move corner dx dy
  end

class polygon corners : shape =
  (* Goes over the sides with the corner each comes from and the one it goes to. *)
  let fold_sides add start =
    let last = ref corners.(Array.length corners - 1) in
    Array.fold_left
      (fun sum corner ->
        let sum = add sum !last corner in
        last := corner;
        sum)
      start corners
  in
  object
    method kind = Polygon

    method area =
      let add sum last corner =
        let one = last.x *. corner.y in
        let other = corner.x *. last.y in
        sum +. (one -. other)
      in
      Float.abs (fold_sides add 0.) /. 2.

    method bounds =
      let extend bounds corner =
        {
          min_x = Float.min bounds.min_x corner.x;
          min_y = Float.min bounds.min_y corner.y;
          max_x = Float.max bounds.max_x corner.x;
          max_y = Float.max bounds.max_y corner.y;
        }
      in
      let nothing =
        { min_x = Float.infinity; min_y = Float.infinity; max_x = Float.neg_infinity; max_y = Float.neg_infinity }
      in
      Array.fold_left extend nothing corners

    (** The even-odd rule. *)
    method contains x y =
      let crosses last corner =
        corner.y > y <> (last.y > y) && x < ((last.x -. corner.x) *. (y -. corner.y) /. (last.y -. corner.y)) +. corner.x
      in
      fold_sides (fun inside last corner -> if crosses last corner then not inside else inside) false

    method move_by dx dy = Array.iter (fun corner -> move corner dx dy) corners
  end
