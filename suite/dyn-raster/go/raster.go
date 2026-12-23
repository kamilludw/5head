package main

import "math"

type colour struct{ r, g, b, a int }

type roundedRect struct{ x, y, width, height, radius int }

func circle(centreX, centreY, radius int) roundedRect {
	return roundedRect{centreX - radius, centreY - radius, 2 * radius, 2 * radius, radius}
}

type canvas struct {
	width, height int
	pixels        []uint8 // RGBA, row by row
}

func newCanvas(width, height int) *canvas {
	return &canvas{width, height, make([]uint8, width*height*4)}
}

func (c *canvas) fillGradient(from, to colour, dx, dy int) {
	length := c.width*dx + c.height*dy
	stepX := dx << 24 / length
	stepY := dy << 24 / length
	offset := 0
	for y := range c.height {
		for x := range c.width {
			t := (x*stepX + y*stepY) >> 8
			c.pixels[offset] = uint8(from.r + (to.r-from.r)*t>>16)
			c.pixels[offset+1] = uint8(from.g + (to.g-from.g)*t>>16)
			c.pixels[offset+2] = uint8(from.b + (to.b-from.b)*t>>16)
			c.pixels[offset+3] = 255
			offset += 4
		}
	}
}

func (c *canvas) fillRect(rect roundedRect, col colour) {
	for row := range rect.height {
		inset := cornerInset(rect, row)
		c.fillSpan(rect.y+row, rect.x+inset, rect.x+rect.width-inset, col)
	}
}

func (c *canvas) drawText(x, y, scale int, text string, col colour) {
	left := x
	for _, char := range text {
		for row, bits := range glyph(char) {
			for column := range 5 {
				if bits>>(4-column)&1 == 0 {
					continue
				}
				from := left + column*scale
				for line := range scale {
					c.fillSpan(y+row*scale+line, from, from+scale, col)
				}
			}
		}
		left += 6 * scale
	}
}

func (c *canvas) dropShadow(rect roundedRect, blur int, col colour) {
	margin := 2 * blur
	mask := blurredMask(rect, blur, margin)
	maskWidth, maskHeight := rect.width+2*margin, rect.height+2*margin
	left, top := rect.x-margin, rect.y-margin
	for py := max(top, 0); py < min(top+maskHeight, c.height); py++ {
		for px := max(left, 0); px < min(left+maskWidth, c.width); px++ {
			coverage := int(mask[(py-top)*maskWidth+px-left])
			c.blend((py*c.width+px)*4, col, over255(coverage*col.a))
		}
	}
}

// shrink needs a new size that is smaller in both directions.
func (c *canvas) shrink(width, height int) *canvas {
	out := newCanvas(width, height)
	stride := c.width * 4
	stepX := c.width << 16 / width
	stepY := c.height << 16 / height
	offset := 0
	for y := range height {
		sourceY := y*stepY + (stepY-65_536)>>1
		weightY := sourceY >> 8 & 255
		row := sourceY >> 16 * stride
		for x := range width {
			sourceX := x*stepX + (stepX-65_536)>>1
			weightX := sourceX >> 8 & 255
			at := row + sourceX>>16*4
			for channel := at; channel < at+4; channel++ {
				above := int(c.pixels[channel])*(256-weightX) + int(c.pixels[channel+4])*weightX
				below := int(c.pixels[channel+stride])*(256-weightX) + int(c.pixels[channel+stride+4])*weightX
				out.pixels[offset] = uint8((above*(256-weightY) + below*weightY + 32_768) >> 16)
				offset++
			}
		}
	}
	return out
}

// scanlines returns the image as PNG stores it before compression: each row after a byte that says it is not filtered.
func (c *canvas) scanlines() []uint8 {
	stride := c.width * 4
	lines := make([]uint8, 0, (stride+1)*c.height)
	for y := range c.height {
		lines = append(lines, 0)
		lines = append(lines, c.pixels[y*stride:(y+1)*stride]...)
	}
	return lines
}

func (c *canvas) fillSpan(y, from, to int, col colour) {
	if y < 0 || y >= c.height {
		return
	}
	row := y * c.width
	for x := max(from, 0); x < min(to, c.width); x++ {
		c.blend((row+x)*4, col, col.a)
	}
}

func (c *canvas) blend(offset int, col colour, alpha int) {
	pixel := c.pixels[offset : offset+3]
	pixel[0] = uint8(over255(col.r*alpha + int(pixel[0])*(255-alpha)))
	pixel[1] = uint8(over255(col.g*alpha + int(pixel[1])*(255-alpha)))
	pixel[2] = uint8(over255(col.b*alpha + int(pixel[2])*(255-alpha)))
}

// over255 is x / 255 rounded to the nearest integer, for the products of two bytes.
func over255(x int) int {
	return (x + 128 + (x+128)>>8) >> 8
}

// cornerInset is how many pixels the rounded corners take from either end of a row.
func cornerInset(rect roundedRect, row int) int {
	// Twice the distance between the centres of the row and of the corner's circle.
	distance := max(2*(rect.radius-row)-1, 2*(row-rect.height+rect.radius)+1)
	if distance < 0 {
		return 0
	}
	chord := math.Sqrt(float64(4*rect.radius*rect.radius - distance*distance))
	return int(math.Ceil(float64(rect.radius) - chord/2 - 0.5))
}

func blurredMask(rect roundedRect, blur, margin int) []uint8 {
	maskWidth, maskHeight := rect.width+2*margin, rect.height+2*margin
	mask := make([]uint8, maskWidth*maskHeight)
	for row := range rect.height {
		inset := cornerInset(rect, row)
		start := (row+margin)*maskWidth + margin
		span := mask[start+inset : start+rect.width-inset]
		for i := range span {
			span[i] = 255
		}
	}
	rowsDone := make([]uint8, len(mask))
	for range 2 {
		blurRows(mask, rowsDone, maskWidth, blur)
		blurColumns(rowsDone, mask, maskWidth, blur)
	}
	return mask
}

func blurRows(source, target []uint8, width, radius int) {
	reciprocal := 65_536 / (2*radius + 1)
	for row := 0; row < len(source); row += width {
		sum := 0
		for x := range radius {
			sum += int(source[row+x])
		}
		for x := range width {
			if x+radius < width {
				sum += int(source[row+x+radius])
			}
			if x > radius {
				sum -= int(source[row+x-radius-1])
			}
			target[row+x] = uint8((sum*reciprocal + 32_768) >> 16)
		}
	}
}

// blurColumns keeps one running sum per column, so that memory is read row by row.
func blurColumns(source, target []uint8, width, radius int) {
	reciprocal := 65_536 / (2*radius + 1)
	reach := radius * width
	sums := make([]int, width)
	for i := range reach {
		sums[i%width] += int(source[i])
	}
	for row := 0; row < len(source); row += width {
		for x := range width {
			sum := sums[x]
			if row+reach < len(source) {
				sum += int(source[row+reach+x])
			}
			if row > reach {
				sum -= int(source[row-reach-width+x])
			}
			sums[x] = sum
			target[row+x] = uint8((sum*reciprocal + 32_768) >> 16)
		}
	}
}

// adler32 needs a lineLength below 3800, or the sums outgrow 31 bits before they are reduced.
func adler32(bytes []uint8, lineLength int) uint32 {
	a, b := uint32(1), uint32(0)
	for line := 0; line < len(bytes); line += lineLength {
		for _, value := range bytes[line : line+lineLength] {
			a += uint32(value)
			b += a
		}
		a %= 65_521
		b %= 65_521
	}
	return b<<16 | a
}

var crcTable = makeCRCTable()

func makeCRCTable() (table [256]uint32) {
	for n := range table {
		c := uint32(n)
		for range 8 {
			if c&1 == 1 {
				c = 0xedb88320 ^ c>>1
			} else {
				c >>= 1
			}
		}
		table[n] = c
	}
	return table
}

func crc32(bytes []uint8) uint32 {
	crc := uint32(0xffffffff)
	for _, value := range bytes {
		crc = crcTable[uint8(crc)^value] ^ crc>>8
	}
	return ^crc
}
