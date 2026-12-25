module Main (main) where

import Control.Monad (forM_, replicateM_)
import Control.Monad.ST (ST)
import Control.Monad.State.Strict (StateT, evalStateT, runState)
import Control.Monad.Trans.Class (lift)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Word (Word32)
import Lib
import Lib.Pool (Screen (..), makePool)
import Raster

sceneWidth, sceneHeight :: Int
sceneWidth = 1280
sceneHeight = 720

white, ink, shadow :: Colour
white = Colour {r = 255, g = 255, b = 255, a = 255}
ink = Colour {r = 24, g = 26, b = 38, a = 255}
shadow = Colour {r = 0, g = 0, b = 0, a = 150}

products :: Vector Text
products = V.fromList ["UMBRELLA", "RAIN COAT", "BOOTS & CO", "SUN CREAM", "THERMOS", "EARBUDS", "SCARF", "LEMONADE"]

drawColour :: (Monad m) => Int -> StateT Rng m Colour
drawColour a = do
  r <- below 256
  g <- below 256
  b <- below 256
  pure Colour {r, g, b, a}

makeScene :: Screen -> Canvas s -> StateT Rng (ST s) ()
makeScene screen canvas = do
  from <- drawColour 255
  to <- drawColour 255
  dx <- below 4
  dy <- (1 +) <$> below 3
  lift (fillGradient canvas from to dx dy)
  replicateM_ 16 $ do
    rect <- circle <$> below sceneWidth <*> below sceneHeight <*> ((20 +) <$> below 180)
    alpha <- (20 +) <$> below 60
    colour <- drawColour alpha
    lift (fillRect canvas rect colour)
  let city = T.toUpper screen.city
  lift (drawText canvas 66 46 8 city shadow)
  lift (drawText canvas 60 40 8 city white)
  forM_ [60, 460, 860] $ \x -> do
    y <- (150 +) <$> below 30
    makeCard canvas x y
  let open = T.concat [" - OPEN ", T.show screen.openHour, "-", T.show screen.closeHour, "!"]
      footer = T.concat [T.toUpper screen.name, " - ", screen.code, open]
  lift (fillRect canvas RoundedRect {x = 40, y = 640, width = sceneWidth - 80, height = 50, radius = 12} shadow)
  lift (drawText canvas 60 655 3 footer white)

makeCard :: Canvas s -> Int -> Int -> StateT Rng (ST s) ()
makeCard canvas x y = do
  radius <- (8 +) <$> below 40
  accent <- drawColour 255
  blur <- (6 +) <$> below 12
  lift $ do
    dropShadow canvas RoundedRect {x = x + 8, y = y + 12, width = 360, height = 420, radius} blur shadow
    fillRect canvas RoundedRect {x, y, width = 360, height = 420, radius} white {a = 225}
    fillRect canvas RoundedRect {x = x + 30, y = y + 90, width = 300, height = 160, radius = 16} accent
  item <- (products !) <$> below 8
  lift (drawText canvas (x + 30) (y + 40) 5 item ink)
  euros <- (1 +) <$> below 99
  cents <- (10 +) <$> below 90
  lift (drawText canvas (x + 30) (y + 280) 8 (T.concat ["€", T.show euros, ".", T.show cents]) ink)
  left <- (1 +) <$> below 20
  lift (drawText canvas (x + 30) (y + 365) 3 (T.concat ["ONLY ", T.show left, " LEFT"]) accent)
  lift (fillRect canvas (circle (x + 325) (y + 220) 55) Colour {r = 214, g = 30, b = 48, a = 240})
  percent <- (10 +) <$> below 80
  lift (drawText canvas (x + 279) (y + 206) 4 (T.concat ["-", T.show percent, "%"]) white)

iteration :: Vector Screen -> Word32 -> Word32
iteration pool seed = hashValue (newHash `add` adler32 (1 + image.width * 4) scan `add` crc32 scan)
  where
    (screen, rng) = runState ((pool !) <$> below (V.length pool)) (newRng seed)
    image = shrink 800 450 (draw sceneWidth sceneHeight (\canvas -> evalStateT (makeScene screen canvas) rng))
    scan = scanlines image

main :: IO ()
main = do
  screens <- prepared (makePool 1000 1)
  run $ \i -> do
    pool <- opaque screens
    pure (iteration pool (fromIntegral i))
