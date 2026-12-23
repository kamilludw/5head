package main

import (
	"fmt"
	"strings"

	lib "fivehead/lib/go"
)

const (
	width  = 1280
	height = 720
)

var (
	white    = colour{255, 255, 255, 255}
	ink      = colour{24, 26, 38, 255}
	shadow   = colour{0, 0, 0, 150}
	products = []string{"UMBRELLA", "RAIN COAT", "BOOTS & CO", "SUN CREAM", "THERMOS", "EARBUDS", "SCARF", "LEMONADE"}
)

func makeColour(rng *lib.Rng, a int) colour {
	return colour{r: rng.Below(256), g: rng.Below(256), b: rng.Below(256), a: a}
}

func makeScene(rng *lib.Rng, screen *lib.Screen) *canvas {
	c := newCanvas(width, height)
	c.fillGradient(makeColour(rng, 255), makeColour(rng, 255), rng.Below(4), 1+rng.Below(3))
	for range 16 {
		shape := circle(rng.Below(width), rng.Below(height), 20+rng.Below(180))
		c.fillRect(shape, makeColour(rng, 20+rng.Below(60)))
	}
	city := strings.ToUpper(screen.City)
	c.drawText(66, 46, 8, city, shadow)
	c.drawText(60, 40, 8, city, white)
	for n := range 3 {
		drawCard(c, rng, 60+n*400, 150+rng.Below(30))
	}
	c.fillRect(roundedRect{40, 640, width - 80, 50, 12}, shadow)
	footer := fmt.Sprintf("%s - %s - OPEN %d-%d!", strings.ToUpper(screen.Name), screen.Code, screen.OpenHour, screen.CloseHour)
	c.drawText(60, 655, 3, footer, white)
	return c
}

func drawCard(c *canvas, rng *lib.Rng, x, y int) {
	radius := 8 + rng.Below(40)
	accent := makeColour(rng, 255)
	c.dropShadow(roundedRect{x + 8, y + 12, 360, 420, radius}, 6+rng.Below(12), shadow)
	c.fillRect(roundedRect{x, y, 360, 420, radius}, colour{255, 255, 255, 225})
	c.fillRect(roundedRect{x + 30, y + 90, 300, 160, 16}, accent)
	c.drawText(x+30, y+40, 5, products[rng.Below(len(products))], ink)
	c.drawText(x+30, y+280, 8, fmt.Sprintf("€%d.%d", 1+rng.Below(99), 10+rng.Below(90)), ink)
	c.drawText(x+30, y+365, 3, fmt.Sprintf("ONLY %d LEFT", 1+rng.Below(20)), accent)
	c.fillRect(circle(x+325, y+220, 55), colour{214, 30, 48, 240})
	c.drawText(x+279, y+206, 4, fmt.Sprintf("-%d%%", 10+rng.Below(80)), white)
}

func main() {
	pool := lib.MakePool(1000, 1)

	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		image := makeScene(rng, &pool[rng.Below(len(pool))]).shrink(800, 450)
		lines := image.scanlines()
		hash := lib.NewHash()
		hash.Add(adler32(lines, 1+image.width*4))
		hash.Add(crc32(lines))
		return hash.Value()
	})
}
