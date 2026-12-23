import { serve } from '../../http/node.ts'
import { handler } from './tiny.ts'

serve(handler)
