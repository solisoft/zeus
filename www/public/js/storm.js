/* The storm of the front page.
 *
 * A shader draws the clouds and, inside them, the Zeus of Otricoli. He shows
 * when lightning strikes. The bolt comes down on the `end` of the arena in the
 * program below, once for each round of its loop, because that is when the
 * memory is freed; then the program prints.
 *
 * Nothing moves between two strikes: the loop stops and the last frame stays.
 * With reduced motion there is only that frame. Without WebGL or this script,
 * the stylesheet shows the face and the page reads the same. */
(function () {
  "use strict";

  var VERTEX = "attribute vec2 at; void main() { gl_Position = vec4(at, 0., 1.); }";
  var FRAGMENT = `
precision highp float;
uniform vec2 size;     // of the canvas, in its own pixels
uniform float scale;   // its pixels for one CSS pixel
uniform float time;
uniform vec4 face;     // centre and size, in CSS pixels
uniform sampler2D zeus;
uniform vec4 bolt;     // from, to
uniform float power;

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}
float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3. - 2. * f);
  return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x),
             mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float layers(vec2 p) {
  float sum = 0., weight = .5;
  for (int i = 0; i < 5; i++) {
    sum += weight * noise(p);
    p = mat2(1.6, 1.2, -1.2, 1.6) * p + 7.3;
    weight *= .5;
  }
  return sum;
}
// Rounded on top like a cumulus: folded noise over a warped one.
float cloud(vec2 p) {
  vec2 warp = vec2(layers(p + time * .02), layers(p + 5.2 - time * .015));
  float body = layers(p * .8 + 1.1 * warp);
  float puffs = 1. - abs(2. * layers(p * 2.1 + 1.3 * warp + time * .01) - 1.);
  return mix(body, puffs * puffs, .46);
}
// Left half of the image: the marble. Right half: how far it stands out.
float marble(vec2 at) { return texture2D(zeus, vec2(at.x * .5, at.y)).r; }
float relief(vec2 at) { return texture2D(zeus, vec2(at.x * .5 + .5, at.y)).r; }

void main() {
  vec2 here = vec2(gl_FragCoord.x, size.y - gl_FragCoord.y) / scale;
  vec2 p = here / vec2(400., 310.);

  vec2 along = bolt.zw - bolt.xy;
  float t = clamp(dot(here - bolt.xy, along) / max(dot(along, along), 1.), 0., 1.);
  vec2 toBolt = bolt.xy + along * t - here;
  float near = length(toBolt);

  float mass = cloud(p);
  vec2 up = normalize(vec2(toBolt.x * power * .004, -1.));
  float edge = clamp((mass - cloud(p + up * .09)) * 2.4 + .42, 0., 1.);

  vec3 deep = vec3(.050, .072, .135), body = vec3(.125, .168, .268), lit = vec3(.420, .505, .640);
  vec3 colour = mix(deep, body, smoothstep(.22, .72, mass));
  colour = mix(colour, lit, edge * edge * .46);
  float light = power * (.07 + .80 * exp(-near / 170.));
  colour += light * (.12 + 1.05 * edge) * vec3(.66, .77, .98);

  vec2 at = (here - face.xy) / face.zw + .5;
  at += (vec2(noise(p * 5. + time * .1), noise(p * 5. + 9.)) - .5) * .012;
  if (at.x > .003 && at.x < .997 && at.y > .003 && at.y < .997) {
    float stone = marble(at), h = relief(at);
    vec2 d = vec2(.006, .005);
    vec3 normal = normalize(vec3(relief(at - vec2(d.x, 0.)) - relief(at + vec2(d.x, 0.)),
                                 relief(at - vec2(0., d.y)) - relief(at + vec2(0., d.y)), .16));
    vec3 from = normalize(vec3(toBolt, 230.));
    float facing = max(dot(normal, from), 0.);
    // Cloud passes in front, more of it away from the middle of the face.
    float away = length((at - vec2(.5, .47)) * vec2(1., .86));
    float veil = smoothstep(.34, .80, layers(p * 1.1 + 3.1 + time * .03) * .8 + away * .95 - .24);
    float shown = smoothstep(.02, .34, h) * (1. - .92 * veil);
    float seen = stone * (.42 + 1.05 * facing * facing) * (.16 + 1.45 * power);
    vec3 skin = mix(colour * .30, vec3(.93, .95, 1.), clamp(seen, 0., 1.));
    colour = mix(colour, skin, shown);
  }
  colour += (hash(gl_FragCoord.xy) - .5) / 160.;
  gl_FragColor = vec4(colour, 1.);
}`;

  var REST = 0.34;        // the light that stays, as on a long exposure
  var LEADER = 130;       // ms for the bolt to come down
  var FADE = 1500;        // ms until the sky is still again
  var WEIGHTS = [1, 0.5, 0.24];  // the bolt, its branches, theirs
  // Strokes, each over the last: width, colour, opacity.
  var CORE = [[3.4, "205,214,255", 0.85], [1.6, "255,255,255", 1]];
  var GLOW = [[40, "140,164,255", 0.05], [18, "150,172,255", 0.12], [7, "170,188,255", 0.34]];
  var FIRST = 11, SECOND = 235; // two bolts that keep clear of the title
  var APART = 520;        // ms between two strikes: never three flashes a second

  function seeded(seed) {
    return function () {
      seed = (seed + 0x6d2b79f5) | 0;
      var t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }

  // A broken line: each half is broken again, half as far.
  function broken(from, to, random, spread) {
    var points = [from, to];
    var far = Math.hypot(to.x - from.x, to.y - from.y);
    for (var reach = far * spread; far > 7; far /= 2, reach *= 0.53) {
      var next = [points[0]];
      for (var i = 1; i < points.length; i++) {
        var a = points[i - 1], b = points[i];
        var length = Math.hypot(b.x - a.x, b.y - a.y) || 1;
        var off = (random() - 0.5) * 2 * reach;
        next.push({
          x: (a.x + b.x) / 2 - ((b.y - a.y) / length) * off,
          y: (a.y + b.y) / 2 + ((b.x - a.x) / length) * off * 0.5
        }, b);
      }
      points = next;
    }
    return points;
  }

  // The bolt and its branches: {points, start, weight}, `start` being how far
  // down the main line a branch leaves it.
  function lightning(from, to, random) {
    var main = broken(from, to, random, 0.085);
    var lines = [{ points: main, start: 0, weight: 1 }];
    function branch(line, count, weight) {
      for (var i = 0; i < count; i++) {
        var place = 0.06 + 0.74 * ((i + random()) / count);
        var root = line.points[Math.floor(place * (line.points.length - 1))];
        var end = line.points[line.points.length - 1];
        var angle = Math.atan2(end.y - root.y, end.x - root.x);
        angle += (random() < 0.5 ? -1 : 1) * (0.35 + random() * 0.55);
        var length = Math.hypot(end.x - root.x, end.y - root.y) * (0.12 + random() * 0.26);
        var tip = { x: root.x + Math.cos(angle) * length, y: root.y + Math.sin(angle) * length };
        var twig = {
          points: broken(root, tip, random, 0.12),
          start: line.start + place * (weight > 0.4 ? 1 : 0.2),
          weight: weight
        };
        lines.push(twig);
        if (weight > 0.4) branch(twig, 2, 0.24);
      }
    }
    branch(lines[0], 7, 0.5);
    return lines;
  }

  function Sky(canvas) {
    var gl = canvas.getContext("webgl", { antialias: false, alpha: false, preserveDrawingBuffer: true });
    if (!gl) return null;
    var program = gl.createProgram();
    [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, FRAGMENT]].forEach(function (part) {
      var shader = gl.createShader(part[0]);
      gl.shaderSource(shader, part[1]);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    });
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return null;
    gl.useProgram(program);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.bindAttribLocation(program, 0, "at");
    gl.vertexAttribPointer(gl.getAttribLocation(program, "at"), 2, gl.FLOAT, false, 0, 0);
    var at = {};
    ["size", "scale", "time", "face", "bolt", "power"].forEach(function (name) {
      at[name] = gl.getUniformLocation(program, name);
    });
    gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, 1, 1, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, new Uint8Array([0]));
    return {
      image: function (image) {
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, gl.LUMINANCE, gl.UNSIGNED_BYTE, image);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      },
      // Clouds have no edge to lose, so a large screen gets fewer pixels.
      resize: function (width, height) {
        var scale = Math.min(window.devicePixelRatio || 1, Math.sqrt(1.8e6 / (width * height)));
        canvas.width = Math.round(width * scale);
        canvas.height = Math.round(height * scale);
        gl.viewport(0, 0, canvas.width, canvas.height);
        gl.uniform2f(at.size, canvas.width, canvas.height);
        gl.uniform1f(at.scale, scale);
      },
      draw: function (time, face, from, to, power) {
        gl.uniform1f(at.time, time);
        gl.uniform4f(at.face, face.x, face.y, face.width, face.height);
        gl.uniform4f(at.bolt, from.x, from.y, to.x, to.y);
        gl.uniform1f(at.power, power);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      },
      // Reading a pixel waits for the drawing.
      wait: function () { gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4)); },
      drop: function () {
        var lose = gl.getExtension("WEBGL_lose_context");
        if (lose) lose.loseContext();
      }
    };
  }

  function start() {
    var storm = document.querySelector("[data-storm]");
    if (!storm || storm.dataset.storm === "on") return;
    storm.dataset.storm = "on";

    var still = window.matchMedia("(prefers-reduced-motion: reduce)");
    var sky = Sky(storm.querySelector(".sky"));
    var core = storm.querySelector(".core"), glow = storm.querySelector(".glow");
    var visage = storm.querySelector(".visage");
    var program = storm.querySelector(".program");
    var freed = storm.querySelector(".freed");
    var replay = storm.querySelector(".replay");
    var width = 0, height = 0;
    var time = 40, bolt = null, frame = 0, last = 0, timers = [], slow = false;
    if (sky) storm.classList.add("live");

    function place(element, side) {
      var box = element.getBoundingClientRect(), base = storm.getBoundingClientRect();
      return {
        x: box.left - base.left + box.width * side,
        y: box.top - base.top + box.height / 2,
        width: box.width,
        height: box.height
      };
    }
    // Down the gap between the words and the face, to the freed memory.
    function aimAtArena(random) {
      var to = place(freed, 1);
      to.x += 6;
      var face = place(visage, 0);
      return { to: to, from: { x: face.x + face.width * 0.14, y: -20 }, lines: null, random: random };
    }
    // Every line of one weight in one path, by every `skip` points: a wide and
    // soft stroke does not show the small bends, and they are what costs.
    function trace(pen, weight, skip) {
      pen.beginPath();
      bolt.lines.forEach(function (line) {
        if (line.weight !== weight) return;
        var points = line.points, end = points[points.length - 1];
        pen.moveTo(points[0].x, points[0].y);
        for (var i = skip; i < points.length - 1; i += skip) pen.lineTo(points[i].x, points[i].y);
        pen.lineTo(end.x, end.y);
      });
    }
    // Drawn once for each strike, at full strength. showBolt() then only changes
    // how much of the two canvases is seen, which costs nothing.
    function drawBolt() {
      [[core, CORE, 1], [glow, GLOW, 8]].forEach(function (part) {
        var pen = part[0].getContext("2d"), ratio = part[0].width / width;
        pen.setTransform(ratio, 0, 0, ratio, 0, 0);
        pen.clearRect(0, 0, width, height);
        pen.globalCompositeOperation = "lighter";
        pen.lineJoin = pen.lineCap = "round";
        WEIGHTS.forEach(function (weight) {
          trace(pen, weight, part[2]);
          part[1].forEach(function (layer) {
            pen.lineWidth = layer[0] * (0.3 + 0.7 * weight);
            pen.strokeStyle = "rgba(" + layer[1] + "," + layer[2] * (0.3 + 0.7 * weight) + ")";
            pen.stroke();
          });
        });
      });
      var pen = glow.getContext("2d"), to = bolt.to;
      var spot = pen.createRadialGradient(to.x, to.y, 0, to.x, to.y, 90);
      spot.addColorStop(0, "rgba(245,232,130,.85)");
      spot.addColorStop(1, "rgba(245,232,130,0)");
      pen.fillStyle = spot;
      pen.fillRect(to.x - 90, to.y - 90, 180, 180);
    }
    function showBolt(progress, strength) {
      core.style.setProperty("--seen", 0.74 + 0.26 * strength);
      glow.style.setProperty("--seen", strength);
      var hidden = height - (bolt.from.y + (bolt.to.y - bolt.from.y) * progress);
      core.style.clipPath = glow.style.clipPath = progress < 1 ? "inset(0 0 " + hidden + "px 0)" : "none";
    }
    function drawSky(power) {
      var face = place(visage, 0.5);
      if (sky) sky.draw(time, face, bolt.from, bolt.to, power);
    }
    function drawStill() {
      storm.classList.add("resting");
      drawSky(REST);
      showBolt(1, 0.14);
    }
    // Without a graphics card the sky takes too long to draw at each frame. It
    // is then drawn once, and only the bolt moves.
    function timeSky() {
      drawStill();
      sky.wait();
      var began = performance.now();
      drawStill();
      sky.wait();
      slow = performance.now() - began > 34;
      if (slow) return;
      showBolt(0, 0);
      drawSky(0);
    }
    function step(now) {
      if (!storm.isConnected) return;
      var age = Math.max(0, now - bolt.at);
      time += Math.min(now - last, 60) / 1000 * Math.max(0, 1 - age / FADE) * 3;
      last = now;
      if (age < LEADER) {
        if (!slow) drawSky(bolt.before + (0.25 - bolt.before) * (age / LEADER));
        showBolt(age / LEADER, 0.05);
      } else {
        if (bolt.hit) { bolt.hit(); bolt.hit = null; }
        var strength = Math.exp(-(age - LEADER) / 260);
        if (!slow) drawSky(REST + (1 - REST) * strength);
        showBolt(1, 0.14 + 0.86 * strength);
      }
      if (age < FADE) frame = requestAnimationFrame(step);
      else drawStill();
    }
    function strike(aim, hit) {
      cancelAnimationFrame(frame);
      storm.classList.remove("resting");
      aim.lines = lightning(aim.from, aim.to, aim.random);
      aim.hit = hit;
      aim.before = bolt && bolt.at ? REST : 0;
      aim.at = last = performance.now();
      bolt = aim;
      drawBolt();
      showBolt(0, 0);
      frame = requestAnimationFrame(step);
    }
    function release() {
      program.classList.remove("freeing");
      void program.offsetWidth;
      program.classList.add("freeing");
    }
    // The loop of the program runs twice: two arenas, two strikes, one line.
    function run(seeds, wait) {
      timers.forEach(clearTimeout);
      program.classList.add("running");
      replay.disabled = true;
      timers = [
        setTimeout(function () { strike(aimAtArena(seeds[0]), release); }, wait),
        setTimeout(function () { strike(aimAtArena(seeds[1]), release); }, wait + 1150),
        setTimeout(function () {
          program.classList.remove("running");
          replay.disabled = false;
        }, wait + 1750)
      ];
    }
    function measure() {
      var box = storm.getBoundingClientRect();
      width = box.width;
      height = box.height;
      [[core, Math.min(window.devicePixelRatio || 1, 1.6)], [glow, 0.5]].forEach(function (part) {
        part[0].width = Math.round(width * part[1]);
        part[0].height = Math.round(height * part[1]);
      });
      if (sky) sky.resize(width, height);
    }
    function settle() {
      measure();
      cancelAnimationFrame(frame);
      bolt = aimAtArena(seeded(SECOND));
      bolt.lines = lightning(bolt.from, bolt.to, bolt.random);
      bolt.at = 0;
      drawBolt();
      drawStill();
    }

    var image = new Image();
    image.onload = image.onerror = function () {
      if (!storm.isConnected) return;
      if (sky && image.naturalWidth) sky.image(image);
      settle();
      if (!still.matches) {
        if (sky) timeSky();
        run([seeded(FIRST), seeded(SECOND)], 450);
        replay.hidden = false;
      }
      var known = width + "x" + height;
      new ResizeObserver(function (entries, observer) {
        if (!storm.isConnected) return observer.disconnect();
        var box = storm.getBoundingClientRect();
        if (box.width + "x" + box.height === known) return;
        known = box.width + "x" + box.height;
        settle();
      }).observe(storm);
    };
    image.src = storm.dataset.zeus;

    replay.addEventListener("click", function () { run([Math.random, Math.random], 0); });
    storm.addEventListener("click", function (event) {
      if (still.matches || event.target.closest("a, button, figure, p, h1")) return;
      if (!bolt || performance.now() - bolt.at < APART) return;
      var base = storm.getBoundingClientRect();
      var to = { x: event.clientX - base.left, y: event.clientY - base.top };
      strike({ to: to, from: { x: to.x + (Math.random() - 0.5) * 420, y: -20 }, random: Math.random });
    });
    document.addEventListener("soli:before-render", function () {
      cancelAnimationFrame(frame);
      timers.forEach(clearTimeout);
      if (sky) sky.drop();
    }, { once: true });
  }

  // Soli swaps the body when a link is followed, and runs a file only once.
  document.addEventListener("soli:load", start);
  start();
})();
