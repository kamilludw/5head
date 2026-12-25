module Main (main) where

import Control.Monad (forM_, replicateM_)
import Control.Monad.ST (ST, runST)
import Control.Monad.State.Strict (State, evalState)
import Data.Vector.Unboxed (Vector, (!))
import Data.Vector.Unboxed qualified as U
import Data.Vector.Unboxed.Mutable (MVector)
import Data.Vector.Unboxed.Mutable qualified as M
import Data.Word (Word32)
import Lib

bodyCount, steps :: Int
bodyCount = 300
steps = 80

dt, softening :: Double
dt = 0.001
softening = 0.01

-- | Along x, y and z.
type Triple = (Double, Double, Double)

data Bodies = Bodies {positions :: Vector Triple, velocities :: Vector Triple, masses :: Vector Double}

makeBodies :: Word32 -> Bodies
makeBodies seed = Bodies {positions, velocities = U.imap balance drawn, masses}
  where
    (positions, drawn, masses) = U.unzip3 (evalState (U.replicateM bodyCount drawBody) (newRng seed))
    momentum axis = U.foldl' (+) 0 (U.zipWith (\velocity mass -> axis velocity * mass) drawn masses)
    balance :: Int -> Triple -> Triple
    balance 0 (vx, vy, vz) =
      ( vx - momentum (\(x, _, _) -> x) / U.head masses,
        vy - momentum (\(_, y, _) -> y) / U.head masses,
        vz - momentum (\(_, _, z) -> z) / U.head masses
      )
    balance _ velocity = velocity

drawBody :: State Rng (Triple, Triple, Double)
drawBody = do
  position <- triple ((\u -> u * 20 - 10) <$> float)
  velocity <- triple (subtract 0.5 <$> float)
  mass <- (0.1 +) <$> float
  pure (position, velocity, mass)
  where
    triple draw = (,,) <$> draw <*> draw <*> draw

simulate :: Bodies -> Bodies
simulate bodies = runST $ do
  positions <- U.thaw bodies.positions
  velocities <- U.thaw bodies.velocities
  replicateM_ steps (advance bodies.masses positions velocities)
  finalPositions <- U.freeze positions
  finalVelocities <- U.freeze velocities
  pure Bodies {positions = finalPositions, velocities = finalVelocities, masses = bodies.masses}

advance :: Vector Double -> MVector s Triple -> MVector s Triple -> ST s ()
advance masses positions velocities = do
  forM_ [0 .. bodyCount - 1] $ \a -> do
    (ax, ay, az) <- M.read positions a
    let massA = masses ! a
    forM_ [a + 1 .. bodyCount - 1] $ \b -> do
      (bx, by, bz) <- M.read positions b
      let massB = masses ! b
          dx = ax - bx
          dy = ay - by
          dz = az - bz
          d2 = dx * dx + dy * dy + dz * dz + softening
          pull = dt / (d2 * sqrt d2)
      M.modify velocities (\(x, y, z) -> (x - dx * massB * pull, y - dy * massB * pull, z - dz * massB * pull)) a
      M.modify velocities (\(x, y, z) -> (x + dx * massA * pull, y + dy * massA * pull, z + dz * massA * pull)) b
  forM_ [0 .. bodyCount - 1] $ \b -> do
    (vx, vy, vz) <- M.read velocities b
    M.modify positions (\(x, y, z) -> (x + dt * vx, y + dt * vy, z + dt * vz)) b

energy :: Bodies -> Double
energy Bodies {positions, velocities, masses} = U.foldl' withBody 0 (U.enumFromN 0 bodyCount)
  where
    withBody total a = U.foldl' withPair (total + 0.5 * massA * (vx * vx + vy * vy + vz * vz)) (U.enumFromTo (a + 1) (bodyCount - 1))
      where
        massA = masses ! a
        (ax, ay, az) = positions ! a
        (vx, vy, vz) = velocities ! a
        withPair rest b = rest - massA * masses ! b / sqrt (dx * dx + dy * dy + dz * dz + softening)
          where
            (bx, by, bz) = positions ! b
            dx = ax - bx
            dy = ay - by
            dz = az - bz

iteration :: Word32 -> Word32
iteration seed = hashValue (U.foldl' addPosition energies after.positions)
  where
    before = makeBodies seed
    after = simulate before
    energies = newHash `addFloat` energy before `addFloat` energy after
    addPosition hash (x, y, z) = hash `addFloat` x `addFloat` y `addFloat` z

main :: IO ()
main = run (pure . iteration . fromIntegral)
