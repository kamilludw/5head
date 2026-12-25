module Main (main) where

import Control.Monad (replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.Bits (shiftL, (.|.))
import Data.Word (Word32)
import Lib

width, height, sphereCount, lightCount, maxReflections :: Int
width = 256
height = 192
sphereCount = 40
lightCount = 2
maxReflections = 3

near, far, ambient, infinity :: Double
near = 1e-6
far = 1000
ambient = 0.1
infinity = 1 / 0

data Vector = Vector {x :: Double, y :: Double, z :: Double}

infixl 6 .+., .-.

infixl 7 *.

(.+.), (.-.) :: Vector -> Vector -> Vector
a .+. b = Vector {x = a.x + b.x, y = a.y + b.y, z = a.z + b.z}
a .-. b = Vector {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z}

(*.) :: Vector -> Double -> Vector
v *. k = Vector {x = v.x * k, y = v.y * k, z = v.z * k}

dot :: Vector -> Vector -> Double
dot a b = a.x * b.x + a.y * b.y + a.z * b.z

norm :: Vector -> Double
norm v = sqrt (dot v v)

unit :: Vector -> Vector
unit v = v *. (1 / norm v)

data Ray = Ray {origin :: Vector, direction :: Vector}

data Material = Material {colour :: Vector, reflects :: Double}

data Sphere = Sphere {centre :: Vector, radius :: Double, material :: Material}

data Light = Light {position :: Vector, brightness :: Double}

data Scene = Scene {camera :: Vector, spheres :: [Sphere], lights :: [Light]}

data Hit = Hit {point :: Vector, normal :: Vector, material :: Material}

up, white, horizon, zenith :: Vector
up = Vector 0 1 0
white = Vector 1 1 1
horizon = Vector 0.8 0.85 0.9
zenith = Vector 0.25 0.45 0.8

lightSquare, darkSquare :: Material
lightSquare = Material {colour = Vector 0.9 0.9 0.85, reflects = 0.2}
darkSquare = Material {colour = Vector 0.15 0.2 0.25, reflects = 0.2}

at :: Ray -> Double -> Vector
at ray distance = ray.origin .+. ray.direction *. distance

-- | Infinity if the ray misses.
distanceToSphere :: Ray -> Sphere -> Double
distanceToSphere ray sphere
  | discriminant < 0 = infinity
  | -b - root > near = -b - root
  | -b + root > near = -b + root
  | otherwise = infinity
  where
    fromCentre = ray.origin .-. sphere.centre
    b = dot fromCentre ray.direction
    c = dot fromCentre fromCentre - sphere.radius * sphere.radius
    discriminant = b * b - c
    root = sqrt discriminant

distanceToFloor :: Ray -> Double
distanceToFloor ray
  | ray.direction.y < 0 && distance > near = distance
  | otherwise = infinity
  where
    distance = -ray.origin.y / ray.direction.y

data Nearest = Nearest {distance :: Double, sphere :: Maybe Sphere}

nearestSphere :: Ray -> [Sphere] -> Nearest
nearestSphere ray = foldl' closer Nearest {distance = far, sphere = Nothing}
  where
    closer nearest sphere
      | distance < nearest.distance = Nearest {distance, sphere = Just sphere}
      | otherwise = nearest
      where
        distance = distanceToSphere ray sphere

findHit :: Scene -> Ray -> Maybe Hit
findHit scene ray
  | toFloor < nearest.distance = Just (floorHit (ray `at` toFloor))
  | otherwise = sphereHit (ray `at` nearest.distance) <$> nearest.sphere
  where
    nearest = nearestSphere ray scene.spheres
    toFloor = distanceToFloor ray
    sphereHit point sphere = Hit {point, normal = unit (point .-. sphere.centre), material = sphere.material}

floorHit :: Vector -> Hit
floorHit point = Hit {point, normal = up, material = if isLight then lightSquare else darkSquare}
  where
    isLight = even (floor point.x + floor point.z :: Int)

-- | The light that falls on the point and comes back to the eye without reflections.
shade :: Scene -> Hit -> Vector -> Vector
shade scene hit reflected = hit.material.colour *. diffuse .+. white *. highlight
  where
    Shine {diffuse, highlight} = foldl' addLight Shine {diffuse = ambient, highlight = 0} scene.lights
    addLight shine light
      | facing <= 0 || any (\sphere -> distanceToSphere shadowRay sphere < distance) scene.spheres = shine
      | otherwise =
          Shine
            { diffuse = shine.diffuse + light.brightness * facing,
              highlight = shine.highlight + light.brightness * max 0 (dot reflected direction) ^ (32 :: Int)
            }
      where
        toLight = light.position .-. hit.point
        distance = norm toLight
        direction = toLight *. (1 / distance)
        facing = dot hit.normal direction
        shadowRay = Ray {origin = hit.point, direction}

data Shine = Shine {diffuse :: Double, highlight :: Double}

trace :: Scene -> Int -> Ray -> Vector
trace scene reflections ray = case findHit scene ray of
  Nothing -> skyColour ray.direction
  Just hit
    | reflections == 0 -> own
    | otherwise -> own *. (1 - hit.material.reflects) .+. seen *. hit.material.reflects
    where
      reflected = ray.direction .-. hit.normal *. (2 * dot ray.direction hit.normal)
      own = shade scene hit reflected
      seen = trace scene (reflections - 1) Ray {origin = hit.point, direction = reflected}

skyColour :: Vector -> Vector
skyColour direction = horizon *. (1 - above) .+. zenith *. above
  where
    above = max 0 direction.y

rayThrough :: Vector -> Int -> Int -> Ray
rayThrough camera column row = Ray {origin = camera, direction = unit (Vector x y 1)}
  where
    x = (2 * (fromIntegral column + 0.5) / fromIntegral width - 1) * 0.8
    y = (1 - 2 * (fromIntegral row + 0.5) / fromIntegral height) * 0.6 - 0.15

toPixel :: Vector -> Word32
toPixel colour = toByte colour.x `shiftL` 16 .|. toByte colour.y `shiftL` 8 .|. toByte colour.z
  where
    toByte channel = floor (sqrt (min 1 channel) * 255 + 0.5)

-- | A number from the first to the sum of both.
between :: Double -> Double -> State Rng Double
between start size = (\u -> start + u * size) <$> float

drawSphere :: State Rng Sphere
drawSphere = do
  radius <- between 0.3 0.9
  x <- subtract 8 <$> between 0 16
  y <- between radius 2
  z <- subtract 4 <$> between 0 16
  colour <- Vector <$> between 0.2 0.8 <*> between 0.2 0.8 <*> between 0.2 0.8
  isMirror <- (== 0) <$> below 3
  pure Sphere {centre = Vector x y z, radius, material = Material {colour, reflects = if isMirror then 0.7 else 0.1}}

drawLight :: State Rng Light
drawLight = do
  x <- subtract 10 <$> between 0 20
  y <- between 6 6
  z <- subtract 10 <$> between 0 10
  brightness <- between 0.4 0.3
  pure Light {position = Vector x y z, brightness}

drawScene :: State Rng Scene
drawScene = do
  x <- subtract 2 <$> between 0 4
  spheres <- replicateM sphereCount drawSphere
  lights <- replicateM lightCount drawLight
  pure Scene {camera = Vector x 2.5 (-9), spheres, lights}

data Image = Image {hash :: Hash, total :: Vector}

iteration :: Word32 -> Word32
iteration seed = hashValue (image.hash `addFloat` image.total.x `addFloat` image.total.y `addFloat` image.total.z)
  where
    scene = evalState drawScene (newRng seed)
    image = foldl' addPixel Image {hash = newHash, total = Vector 0 0 0} [(column, row) | row <- [0 .. height - 1], column <- [0 .. width - 1]]
    addPixel Image {hash, total} (column, row) = Image {hash = add hash (toPixel colour), total = total .+. colour}
      where
        colour = trace scene maxReflections (rayThrough scene.camera column row)

main :: IO ()
main = run (pure . iteration . fromIntegral)
