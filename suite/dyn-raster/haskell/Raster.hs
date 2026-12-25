module Raster
  ( Colour (..),
    RoundedRect (..),
    circle,
    Canvas,
    fillGradient,
    fillRect,
    drawText,
    dropShadow,
    Image (..),
    draw,
    shrink,
    scanlines,
    adler32,
    crc32,
  )
where

import Control.Monad (forM_, unless, when)
import Control.Monad.ST (ST)
import Data.Bits (complement, shiftL, shiftR, testBit, xor, (.&.), (.|.))
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (STVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32, Word8)
import Font (glyph)

-- | Channels from 0 to 255.
data Colour = Colour {r :: Int, g :: Int, b :: Int, a :: Int}

data RoundedRect = RoundedRect {x :: Int, y :: Int, width :: Int, height :: Int, radius :: Int}

circle :: Int -> Int -> Int -> RoundedRect
circle centreX centreY radius =
  RoundedRect {x = centreX - radius, y = centreY - radius, width = 2 * radius, height = 2 * radius, radius}

-- | How many pixels the rounded corners take from either end of a row.
cornerInset :: RoundedRect -> Int -> Int
cornerInset rect row
  | distance < 0 = 0
  | otherwise = ceiling (fromIntegral rect.radius - chord / 2 - 0.5)
  where
    -- Twice the distance between the centres of the row and of the corner's circle.
    distance = max (2 * (rect.radius - row) - 1) (2 * (row - rect.height + rect.radius) + 1)
    chord = sqrt (fromIntegral (4 * rect.radius * rect.radius - distance * distance)) :: Double

-- Drawing

-- | RGBA, row by row.
data Canvas s = Canvas {width :: Int, height :: Int, pixels :: STVector s Word8}

-- | What the action draws on a canvas of this size.
draw :: Int -> Int -> (forall s. Canvas s -> ST s ()) -> Image
draw width height action = Image {width, height, pixels = U.create canvas}
  where
    canvas :: ST s (STVector s Word8)
    canvas = do
      pixels <- M.replicate (width * height * 4) 0
      action Canvas {width, height, pixels}
      pure pixels

fillGradient :: Canvas s -> Colour -> Colour -> Int -> Int -> ST s ()
fillGradient canvas from to dx dy =
  forM_ [0 .. canvas.height - 1] $ \y ->
    forM_ [0 .. canvas.width - 1] $ \x -> do
      let t = (x * stepX + y * stepY) `shiftR` 8
          offset = (y * canvas.width + x) * 4
          channel start end = fromIntegral (start + (((end - start) * t) `shiftR` 16))
      M.write canvas.pixels offset (channel from.r to.r)
      M.write canvas.pixels (offset + 1) (channel from.g to.g)
      M.write canvas.pixels (offset + 2) (channel from.b to.b)
      M.write canvas.pixels (offset + 3) 255
  where
    size = canvas.width * dx + canvas.height * dy
    stepX = (dx `shiftL` 24) `quot` size
    stepY = (dy `shiftL` 24) `quot` size

fillRect :: Canvas s -> RoundedRect -> Colour -> ST s ()
fillRect canvas rect colour = forM_ [0 .. rect.height - 1] $ \row -> do
  let inset = cornerInset rect row
  fillSpan canvas (rect.y + row) (rect.x + inset) (rect.x + rect.width - inset) colour

drawText :: Canvas s -> Int -> Int -> Int -> Text -> Colour -> ST s ()
drawText canvas x y scale text colour =
  forM_ (zip [x, x + 6 * scale ..] (T.unpack text)) $ \(left, char) ->
    forM_ (zip [0 ..] (glyph char)) $ \(row, bits) ->
      forM_ [0 .. 4] $ \column -> when (testBit bits (4 - column)) $ do
        let from = left + column * scale
        forM_ [0 .. scale - 1] $ \line ->
          fillSpan canvas (y + row * scale + line) from (from + scale) colour

-- | Clipped to the canvas.
fillSpan :: Canvas s -> Int -> Int -> Int -> Colour -> ST s ()
fillSpan canvas y from to colour =
  unless (y < 0 || y >= canvas.height) $
    forM_ [max 0 from .. min canvas.width to - 1] $ \x ->
      blend canvas ((y * canvas.width + x) * 4) colour colour.a

blend :: Canvas s -> Int -> Colour -> Int -> ST s ()
blend canvas offset colour alpha = do
  mix offset colour.r
  mix (offset + 1) colour.g
  mix (offset + 2) colour.b
  where
    mix at over = M.modify canvas.pixels (\under -> over255 (over * alpha + fromIntegral under * (255 - alpha))) at

-- | @x / 255@ rounded to the nearest integer, for the products of two bytes.
over255 :: Int -> Word8
over255 x = fromIntegral ((rounded + (rounded `shiftR` 8)) `shiftR` 8)
  where
    rounded = x + 128

-- Shadows

dropShadow :: Canvas s -> RoundedRect -> Int -> Colour -> ST s ()
dropShadow canvas rect blur colour =
  forM_ [max 0 top .. min canvas.height (top + rect.height + 2 * margin) - 1] $ \y ->
    forM_ [max 0 left .. min canvas.width (left + maskWidth) - 1] $ \x -> do
      let coverage = fromIntegral (mask ! ((y - top) * maskWidth + x - left))
      blend canvas ((y * canvas.width + x) * 4) colour (fromIntegral (over255 (coverage * colour.a)))
  where
    margin = 2 * blur
    maskWidth = rect.width + 2 * margin
    left = rect.x - margin
    top = rect.y - margin
    mask = blurredMask rect blur margin

blurredMask :: RoundedRect -> Int -> Int -> Vector Word8
blurredMask rect blur margin = U.create $ do
  mask <- M.replicate (width * (rect.height + 2 * margin)) 0
  forM_ [0 .. rect.height - 1] $ \row -> do
    let inset = cornerInset rect row
    M.set (M.slice ((row + margin) * width + margin + inset) (rect.width - 2 * inset) mask) 255
  rowsDone <- M.replicate (M.length mask) 0
  forM_ [1, 2 :: Int] $ \_ -> do
    blurRows mask rowsDone width blur
    blurColumns rowsDone mask width blur
  pure mask
  where
    width = rect.width + 2 * margin

-- | The mean of as many pixels as the running sum covers.
mean :: Int -> Int -> Word8
mean radius total = fromIntegral ((total * (65_536 `quot` (2 * radius + 1)) + 32_768) `shiftR` 16)

readInt :: STVector s Word8 -> Int -> ST s Int
readInt bytes at = fromIntegral <$> M.read bytes at

blurRows :: STVector s Word8 -> STVector s Word8 -> Int -> Int -> ST s ()
blurRows source target width radius = forM_ [0, width .. M.length source - 1] $ \row -> do
  let go x total = when (x < width) $ do
        entering <- if x + radius < width then readInt source (row + x + radius) else pure 0
        leaving <- if x > radius then readInt source (row + x - radius - 1) else pure 0
        let current = total + entering - leaving
        M.write target (row + x) (mean radius current)
        go (x + 1) current
  M.foldl' (\total value -> total + fromIntegral value) 0 (M.slice row radius source) >>= go 0

-- | Keeps one running sum per column, so that memory is read row by row.
blurColumns :: STVector s Word8 -> STVector s Word8 -> Int -> Int -> ST s ()
blurColumns source target width radius = do
  sums <- M.replicate width 0
  forM_ [0 .. reach - 1] $ \at -> do
    value <- readInt source at
    M.modify sums (+ value) (at `rem` width)
  forM_ [0, width .. M.length source - 1] $ \row ->
    forM_ [0 .. width - 1] $ \x -> do
      total <- M.read sums x
      entering <- if row + reach < M.length source then readInt source (row + reach + x) else pure 0
      leaving <- if row > reach then readInt source (row - reach - width + x) else pure 0
      let current = total + entering - leaving
      M.write sums x current
      M.write target (row + x) (mean radius current)
  where
    reach = radius * width

-- Finished images

-- | RGBA, row by row.
data Image = Image {width :: Int, height :: Int, pixels :: Vector Word8}

-- | The new size must be smaller than the image in both directions.
shrink :: Int -> Int -> Image -> Image
shrink width height image = Image {width, height, pixels}
  where
    stride = image.width * 4
    stepX = (image.width `shiftL` 16) `quot` width
    stepY = (image.height `shiftL` 16) `quot` height
    pixels = U.create $ do
      out <- M.new (width * height * 4)
      forM_ [0 .. height - 1] $ \y -> do
        let sourceY = y * stepY + ((stepY - 65_536) `shiftR` 1)
            weightY = (sourceY `shiftR` 8) .&. 255
            row = (sourceY `shiftR` 16) * stride
        forM_ [0 .. width - 1] $ \x -> do
          let sourceX = x * stepX + ((stepX - 65_536) `shiftR` 1)
              weightX = (sourceX `shiftR` 8) .&. 255
              left = row + (sourceX `shiftR` 16) * 4
          forM_ [0 .. 3] $ \channel -> do
            let at = left + channel
                source offset = fromIntegral (image.pixels ! (at + offset))
                above = source 0 * (256 - weightX) + source 4 * weightX
                below = source stride * (256 - weightX) + source (stride + 4) * weightX
                value = (above * (256 - weightY) + below * weightY + 32_768) `shiftR` 16
            M.write out ((y * width + x) * 4 + channel) (fromIntegral (value :: Int))
      pure out

-- | The image as PNG stores it before compression: each row after a byte that says it is not filtered.
scanlines :: Image -> Vector Word8
scanlines image = U.concat (concatMap line [0 .. image.height - 1])
  where
    line y = [U.singleton 0, U.slice (y * stride) stride image.pixels]
    stride = image.width * 4

data Sums = Sums Word32 Word32

-- | The length of a line must stay below 3800, or the sums outgrow 31 bits before they are reduced.
adler32 :: Int -> Vector Word8 -> Word32
adler32 lineLength bytes = b `shiftL` 16 .|. a
  where
    Sums a b = foldl' addLine (Sums 1 0) [0, lineLength .. U.length bytes - 1]
    addLine before start = Sums (lineA `rem` 65_521) (lineB `rem` 65_521)
      where
        Sums lineA lineB = U.foldl' addByte before (U.slice start lineLength bytes)
    addByte (Sums sumA sumB) byte = Sums next (sumB + next)
      where
        next = sumA + fromIntegral byte

crcTable :: Vector Word32
crcTable = U.generate 256 (\n -> iterate step (fromIntegral n) !! 8)
  where
    step c = if testBit c 0 then 0xedb8_8320 `xor` (c `shiftR` 1) else c `shiftR` 1

crc32 :: Vector Word8 -> Word32
crc32 = complement . U.foldl' step maxBound
  where
    step crc byte = crcTable ! fromIntegral ((crc `xor` fromIntegral byte) .&. 255) `xor` (crc `shiftR` 8)
