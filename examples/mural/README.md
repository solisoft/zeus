# Mural

Wallpapers in the colors of your Omarchy theme, painted on the graphics card by a
[Zeus](https://zeus.solisoft.net) program.

![The window of Mural, with mountains in the colors of Tokyo Night](share/screenshot.jpg)

There are five styles: silk, ridges, contours, waves and bloom. Each picture has a
number, and the same number always gives the same picture. It follows the theme
while the window is open, light or dark, and speaks English, Danish and French.

| Key | |
|---|---|
| `Space` | paint another one |
| `1` to `5` | change the style, and `6` for your places |
| `←` `→` | go back and forward, as `Ctrl+Z` and `Ctrl+Shift+Z` do |
| `W` | set as wallpaper |
| `S` | save in your pictures |
| `?` | show the shortcuts |
| `Q` | quit |

`W` puts the picture in `~/.config/omarchy/backgrounds/<theme>`, where Omarchy
looks for the backgrounds of a theme, so it is also in the background switcher.

## Your places

Mural also shows pictures of your own, beside the ones Zeus paints. Put them in
`~/.local/share/mural/places`, and a sixth style, Places, appears the next time it
starts. Their names say what they are: `hong-kong-evening.jpg` is “Hong Kong, in the
evening”. The time can be `dawn`, `day`, `evening` or `night`, or be left out.

It starts with the place your theme is named after, if there is one, by day for a
light theme and in the evening for a dark one. `Space` goes to the next place. They
keep their own colors, and are cut to the shape of your screen. Mural comes with none.

## Without a window

```bash
mural render wall.png --style waves --number 42 --size 3840x2160 --theme gruvbox --json
mural render wall.png --place hong-kong-evening
```

## Build it

It takes `zeus`, `clang`, `cmake` and Qt 6, which Omarchy has but for the first
two. In the repository of Zeus, the compiler of `target/release` is used first.

```bash
bin/build                                # build/mural
bin/test                                 # the window, the commands and the pictures
cmake --install build --prefix ~/.local  # in the launcher
```

## How it is made

`src/paint.zs` is 420 lines of Zeus: one `gpu for` over the pixels, the five
styles, and the mix of colors in Oklab. `zeus build src/paint.zs --lib` makes a
library and `paint.h`, and `src/painter.cpp` calls it with the memory of a
`QImage`, which Zeus fills without a copy. Without a graphics card, the same loop
runs on all the cores.

The rest follows Omarchy's own applications: C++ and Qt Quick, one window, the
keyboard first.
