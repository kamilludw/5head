import { serve } from '../../http/node.ts'
import { handler } from './bid.ts'

serve(handler)
