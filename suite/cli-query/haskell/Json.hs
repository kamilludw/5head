module Json (Json (..), pretty) where

import Data.Aeson (toEncoding)
import Data.Aeson.Encoding (fromEncoding)
import Data.ByteString.Builder (Builder, intDec)
import Data.List (intersperse)
import Data.Text (Text)

-- | JSON whose members keep the order they are written in, which aeson's 'Data.Aeson.Value' doesn't.
data Json = Object [(Text, Json)] | List [Json] | Text Text | Int Int

-- | Indented by two spaces.
pretty :: Json -> Builder
pretty = go "\n"
  where
    go line json = case json of
      Object members -> block "{" "}" [string key <> ": " <> go (line <> "  ") value | (key, value) <- members]
      List items -> block "[" "]" (map (go (line <> "  ")) items)
      Text text -> string text
      Int n -> intDec n
      where
        block open close [] = open <> close
        block open close parts = open <> indented <> mconcat (intersperse ("," <> indented) parts) <> line <> close
        indented = line <> "  "
    string = fromEncoding . toEncoding
