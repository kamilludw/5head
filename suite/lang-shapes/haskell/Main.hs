module Main (main) where

import Control.DeepSeq (NFData (..))
import Control.Monad (forM_, replicateM_, when)
import Control.Monad.State.Strict (State, StateT, evalState, evalStateT)
import Data.Vector.Strict qualified as V
import Data.Vector.Strict.Mutable (IOVector)
import Data.Vector.Strict.Mutable qualified as MV
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib
import Lib.Math (cos, sin)
import Prelude hiding (cos, sin)

shapeCount, driftCount, samples, kindCount :: Int
shapeCount = 300_000
driftCount = 64
samples = 200_000
kindCount = 8

world, windowSize :: Double
world = 4000
windowSize = 2000

data Kind
  = RectangleKind
  | CircleKind
  | EllipseKind
  | TriangleKind
  | RingKind
  | CapsuleKind
  | RoundedRectangleKind
  | PolygonKind
  deriving stock (Enum)

data Point = Point {x :: Double, y :: Double}

data Bounds = Bounds {minX :: Double, minY :: Double, maxX :: Double, maxY :: Double}

class Shape shape where
  kind :: shape -> Kind
  area :: shape -> Double
  bounds :: shape -> Bounds
  contains :: shape -> Point -> Bool
  moveBy :: Point -> shape -> shape

-- | A shape of a class known only at run time.
data AnyShape = forall shape. (Shape shape) => AnyShape shape

-- | Every field of every shape is strict.
instance NFData AnyShape where
  rnf shape = shape `seq` ()

plus :: Point -> Point -> Point
plus a b = Point (a.x + b.x) (a.y + b.y)

around :: Point -> Double -> Double -> Bounds
around centre radiusX radiusY =
  Bounds (centre.x - radiusX) (centre.y - radiusY) (centre.x + radiusX) (centre.y + radiusY)

overlaps :: Bounds -> Bounds -> Bool
overlaps a b = a.minX <= b.maxX && a.maxX >= b.minX && a.minY <= b.maxY && a.maxY >= b.minY

data Rectangle = Rectangle {at :: {-# UNPACK #-} Point, width :: Double, height :: Double}

instance Shape Rectangle where
  kind _ = RectangleKind
  area r = r.width * r.height
  bounds r = Bounds r.at.x r.at.y (r.at.x + r.width) (r.at.y + r.height)
  contains r p = p.x >= r.at.x && p.x <= r.at.x + r.width && p.y >= r.at.y && p.y <= r.at.y + r.height
  moveBy drift (Rectangle at width height) = Rectangle (plus at drift) width height

data Circle = Circle {centre :: {-# UNPACK #-} Point, radius :: Double}

instance Shape Circle where
  kind _ = CircleKind
  area c = pi * c.radius * c.radius
  bounds c = around c.centre c.radius c.radius
  contains c p = dx * dx + dy * dy <= c.radius * c.radius
    where
      dx = p.x - c.centre.x
      dy = p.y - c.centre.y
  moveBy drift (Circle centre radius) = Circle (plus centre drift) radius

data Ellipse = Ellipse {centre :: {-# UNPACK #-} Point, radiusX :: Double, radiusY :: Double}

instance Shape Ellipse where
  kind _ = EllipseKind
  area e = pi * e.radiusX * e.radiusY
  bounds e = around e.centre e.radiusX e.radiusY
  contains e p = dx * dx + dy * dy <= 1
    where
      dx = (p.x - e.centre.x) / e.radiusX
      dy = (p.y - e.centre.y) / e.radiusY
  moveBy drift (Ellipse centre radiusX radiusY) = Ellipse (plus centre drift) radiusX radiusY

data Triangle = Triangle {a :: {-# UNPACK #-} Point, b :: {-# UNPACK #-} Point, c :: {-# UNPACK #-} Point}

-- | Twice the signed area of the triangle.
cross :: Point -> Point -> Point -> Double
cross a b p = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)

instance Shape Triangle where
  kind _ = TriangleKind
  area t = abs (cross t.a t.b t.c) / 2
  bounds (Triangle a b c) =
    Bounds
      { minX = a.x `min` b.x `min` c.x,
        minY = a.y `min` b.y `min` c.y,
        maxX = a.x `max` b.x `max` c.x,
        maxY = a.y `max` b.y `max` c.y
      }
  contains (Triangle a b c) p = (ab >= 0 && bc >= 0 && ca >= 0) || (ab <= 0 && bc <= 0 && ca <= 0)
    where
      ab = cross a b p
      bc = cross b c p
      ca = cross c a p
  moveBy drift (Triangle a b c) = Triangle (plus a drift) (plus b drift) (plus c drift)

data Ring = Ring {centre :: {-# UNPACK #-} Point, outer :: Double, inner :: Double}

instance Shape Ring where
  kind _ = RingKind
  area r = pi * (r.outer * r.outer - r.inner * r.inner)
  bounds r = around r.centre r.outer r.outer
  contains r p = square <= r.outer * r.outer && square >= r.inner * r.inner
    where
      dx = p.x - r.centre.x
      dy = p.y - r.centre.y
      square = dx * dx + dy * dy
  moveBy drift (Ring centre outer inner) = Ring (plus centre drift) outer inner

data Capsule = Capsule
  { from :: {-# UNPACK #-} Point,
    -- | From one end of the segment to the other; never negative.
    along :: {-# UNPACK #-} Point,
    radius :: Double
  }

instance Shape Capsule where
  kind _ = CapsuleKind
  area c = pi * c.radius * c.radius + 2 * c.radius * sqrt (c.along.x * c.along.x + c.along.y * c.along.y)
  bounds c =
    Bounds
      { minX = c.from.x - c.radius,
        minY = c.from.y - c.radius,
        maxX = c.from.x + c.along.x + c.radius,
        maxY = c.from.y + c.along.y + c.radius
      }
  contains (Capsule from along radius) p = awayX * awayX + awayY * awayY <= radius * radius
    where
      dx = p.x - from.x
      dy = p.y - from.y
      t = (dx * along.x + dy * along.y) / (along.x * along.x + along.y * along.y)
      nearest = max t 0 `min` 1
      awayX = dx - nearest * along.x
      awayY = dy - nearest * along.y
  moveBy drift (Capsule from along radius) = Capsule (plus from drift) along radius

data RoundedRectangle = RoundedRectangle
  {at :: {-# UNPACK #-} Point, width :: Double, height :: Double, corner :: Double}

instance Shape RoundedRectangle where
  kind _ = RoundedRectangleKind
  area r = r.width * r.height - (4 - pi) * r.corner * r.corner
  bounds r = Bounds r.at.x r.at.y (r.at.x + r.width) (r.at.y + r.height)

  -- Within the corner radius of the rectangle that the centres of the four corner circles span.
  contains (RoundedRectangle at width height corner) p = dx * dx + dy * dy <= corner * corner
    where
      dx = (at.x + corner - p.x) `max` 0 `max` (p.x - (at.x + width - corner))
      dy = (at.y + corner - p.y) `max` 0 `max` (p.y - (at.y + height - corner))
  moveBy drift (RoundedRectangle at width height corner) = RoundedRectangle (plus at drift) width height corner

newtype Polygon = Polygon (Vector (Double, Double))

-- | Goes over every side as the corner it comes from and the one it goes to.
foldSides :: (total -> Point -> Point -> total) -> total -> Polygon -> total
foldSides step start (Polygon corners) = U.ifoldl' side start corners
  where
    side total i corner = step total (uncurry Point (corners ! before i)) (uncurry Point corner)
    before i = if i == 0 then U.length corners - 1 else i - 1

instance Shape Polygon where
  kind _ = PolygonKind
  area polygon = abs (foldSides (\total a b -> total + (a.x * b.y - b.x * a.y)) 0 polygon) / 2
  bounds (Polygon corners) = U.foldl' extend (Bounds infinity infinity (-infinity) (-infinity)) corners
    where
      infinity = 1 / 0
      extend box (x, y) = Bounds (min box.minX x) (min box.minY y) (max box.maxX x) (max box.maxY y)
  contains polygon p = foldSides (\inside a b -> inside /= crosses a b) False polygon
    where
      crosses a b = (b.y > p.y) /= (a.y > p.y) && p.x < (a.x - b.x) * (p.y - b.y) / (a.y - b.y) + b.x
  moveBy drift (Polygon corners) = Polygon (U.map (\(x, y) -> (x + drift.x, y + drift.y)) corners)

drawSize :: State Rng Double
drawSize = (\u -> 4 + u * 36) <$> float

drawShape :: State Rng AnyShape
drawShape = do
  drawn <- toEnum <$> below kindCount
  x <- (* world) <$> float
  y <- (* world) <$> float
  let at = Point x y
  case drawn of
    RectangleKind -> AnyShape <$> (Rectangle at <$> drawSize <*> drawSize)
    CircleKind -> AnyShape . Circle at <$> drawSize
    EllipseKind -> AnyShape <$> (Ellipse at <$> drawSize <*> drawSize)
    TriangleKind -> do
      s1 <- drawSize
      s2 <- drawSize
      s3 <- drawSize
      s4 <- drawSize
      pure (AnyShape (Triangle at (Point (x + s1) (y + s2)) (Point (x - s3) (y + s4))))
    RingKind -> do
      outer <- drawSize
      inner <- (outer *) <$> float
      pure (AnyShape (Ring at outer inner))
    CapsuleKind -> do
      along <- Point <$> drawSize <*> drawSize
      AnyShape . Capsule at along . (/ 2) <$> drawSize
    RoundedRectangleKind -> do
      width <- drawSize
      height <- drawSize
      corner <- (\u -> u * min width height / 2) <$> float
      pure (AnyShape (RoundedRectangle at width height corner))
    PolygonKind -> do
      count <- (5 +) <$> below 4
      corners <- U.generateM count $ \k -> do
        let angle = fromIntegral k / fromIntegral count * 2 * pi
        distance <- drawSize
        pure (x + distance * cos angle, y + distance * sin angle)
      pure (AnyShape (Polygon corners))

iteration :: IOVector AnyShape -> StateT Rng IO Word32
iteration shapes = do
  drifts <- U.replicateM driftCount $ do
    dx <- (\u -> (u - 0.5) * 8) <$> float
    dy <- (\u -> (u - 0.5) * 8) <$> float
    pure (dx, dy)
  left <- (* windowSize) <$> float
  top <- (* windowSize) <$> float
  let window = Bounds left top (left + windowSize) (top + windowSize)
  -- Per kind the shapes in the window, their area and the hits.
  totals <- M.replicate kindCount (0 :: Int, 0, 0 :: Int)

  forM_ [0 .. shapeCount - 1] $ \j -> do
    AnyShape shape <- MV.read shapes j
    let moved = moveBy (uncurry Point (drifts ! (j `rem` driftCount))) shape
    MV.write shapes j (AnyShape moved)
    when (bounds moved `overlaps` window) $
      M.modify totals (\(count, sum', hits) -> (count + 1, sum' + area moved, hits)) (fromEnum (kind moved))

  replicateM_ samples $ do
    AnyShape shape <- below shapeCount >>= MV.read shapes
    let box = bounds shape
    x <- (\u -> box.minX + u * (box.maxX - box.minX)) <$> float
    y <- (\u -> box.minY + u * (box.maxY - box.minY)) <$> float
    when (contains shape (Point x y)) $
      M.modify totals (\(count, sum', hits) -> (count, sum', hits + 1)) (fromEnum (kind shape))

  hashValue . U.foldl' hashTotal newHash <$> U.freeze totals
  where
    hashTotal hash (count, sum', hits) = hash `addInt` count `addFloat` sum' `addInt` hits

main :: IO ()
main = do
  shapes <- prepared (evalState (V.replicateM shapeCount drawShape) (newRng 11)) >>= V.thaw
  run $ \i -> evalStateT (iteration shapes) (newRng (fromIntegral i))
