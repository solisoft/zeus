# The demos of the site. `<!-- demo water -->` in a page puts one there. Each has a
# scene, public/js/demos/NAME.js, and a program in Zeus and in JavaScript.
const DEMOS = {
  "temple": {
    "program": "temple",
    "picture": "temple",
    "unit": "frame",
    "button": "Another day",
    "label": "A Greek temple of marble, in the light of a sun that follows the pointer"
  },
  "water": {
    "program": "ripples",
    "picture": "water",
    "unit": "frame",
    "button": "Drop a stone",
    "label": "The Zeus of Otricoli, under water that moves with the pointer"
  },
  "network": {
    "program": "network",
    "picture": "water",
    "unit": "step",
    "button": "Forget everything",
    "label": "The Zeus of Otricoli, as a neural network that is learning it draws it"
  },
  "dust": {
    "program": "dust",
    "picture": "zeus",
    "unit": "frame",
    "button": "Scatter",
    "label": "The Zeus of Otricoli, in grains of marble that the pointer pushes away"
  },
  "storm": {
    "program": "storm",
    "picture": "sky",
    "unit": "frame",
    "button": "Strike",
    "label": "A stormy sky at night, lit by lightning"
  },
  "scribe": {
    "program": "scribe",
    "picture": "water",
    "unit": "character",
    "button": "Another page",
    "label": "A text that a small language model writes, and the characters that could come next"
  }
}

class Demos
  static def names
    DEMOS.keys
  end

  static def open(name)
    DEMOS[name]
  end

  # What a page writes where it wants the demo.
  static def mark(name)
    "<!-- demo #{name} -->"
  end
end
