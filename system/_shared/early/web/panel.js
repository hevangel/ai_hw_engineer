const $ = (id) => document.getElementById(id);
const put = (id, text) => {
  $(id).textContent = text;
};
const c = await (await fetch("/api/panel")).json();
const decimal = ["patch", "decimal", "drum"].includes(c.fmt);
const number = (hex) => BigInt("0x" + hex);
const bits = (hex, n) => number(hex).toString(2).padStart(n, "0").slice(-n);
const format = (hex) => (decimal ? hex : number(hex).toString());
document.title = c.title;
for (const field of [
  "year",
  "summary",
  "why",
  "instrument",
  "lesson",
  "task",
  "experiment",
])
  put(field, c[field]);
put("name", c.title);
put("guide", c.lesson);
put("scope", c.limits);
put(
  "kind",
  [504, 505, 509].includes(c.issue)
    ? c.issue === 509
      ? "Adapted historical listing"
      : "Historical listing"
    : "Practice program",
);
$("reference").href = c.listing || c.source;
$("issue").href = c.link;
$("address").max = Math.min(127, c.depth - 1);
$("address").value = c.watch;
$("watch").firstChild.data = "Line " + c.watch;
for (const tab of ["console", "tutorial"]) {
  $(tab + "Tab").onclick = () => {
    for (const name of ["console", "tutorial"]) {
      $(name).hidden = name !== tab;
      $(name + "Tab").setAttribute("aria-pressed", name === tab);
    }
  };
}

let memory = Array(Math.min(c.depth, 128)).fill("0"),
  running = false,
  timer;
function select() {
  $("word").value = memory[$("address").value] || "";
}
$("address").oninput = select;
function readPair() {
  const value = number(memory[$("location").value] || "0");
  for (const side of ["left", "right"]) {
    const half = Number((value >> (side === "left" ? 20n : 0n)) & 0xfffffn);
    $(side).value = String(half >> 12);
    $(side + "Address").value = half & 4095;
  }
}
if (c.orders) {
  $("pairs").hidden = false;
  $("depositHelp").hidden = true;
  for (const side of ["left", "right"]) {
    $(side).required = true;
    for (const [code, name] of Object.entries(c.orders))
      $(side).add(new Option(name, code));
  }
  $("location").oninput = readPair;
  $("pairForm").onsubmit = (e) => {
    e.preventDefault();
    const half = (side) =>
      BigInt($(side).value) * 4096n + BigInt($(side + "Address").value);
    request("PUT", {
      address: Number($("location").value),
      word: ((half("left") << 20n) | half("right")).toString(16),
    });
  };
}
if (c.deck) {
  $("punch").hidden = $("cardLesson").hidden = false;
  $("deck").onclick = () => request("DECK");
}
if (c.tape) {
  $("depositHelp").hidden = true;
  $("tape").hidden = $("paper").hidden = false;
  $("source").value = c.tape.join(" ");
  $("mount").onclick = () => request("MOUNT", { source: $("source").value });
}
function render(s) {
  if (c.tape) {
    put("frames", s.frames + " / " + s.length);
    put("roll", s.paper || "No output yet");
    if (s.fault)
      put(
        "error",
        "Check the tape and order at line " +
          s.pc +
          ". Mount again to restart.",
      );
  }
  running = s.running;
  put(
    "status",
    s.fault ? "Fault" : s.halted ? "Stopped" : running ? "Running" : "Ready",
  );
  put("run", running ? "Pause" : "Run");
  $("run").disabled = !!(s.halted || s.fault);
  $("step").disabled = running || $("run").disabled;
  put("pc", s.pc);
  put("count", s.cycles.toLocaleString("en-US"));
  if (s.memory) {
    memory = s.memory;
    select();
    const deckLoaded = c.deck && memory[0] === "1000";
    const watch = deckLoaded ? 28 : c.watch;
    if (c.deck) {
      $("watch").firstChild.data = "Line " + watch;
      put("kind", deckLoaded ? "Adapted SOAP example" : "Practice program");
      put("task", deckLoaded ? "Punch a table" : c.task);
      put(
        "lesson",
        deckLoaded
          ? "Each card gives x and 2x² + 3x + 4. Read the two groups of ten columns. After 100 cards the last pair should be 100 and 20,304. Reset returns to drum scheduling."
          : c.lesson,
      );
    }
    let answer = format(memory[watch]);
    if (c.id === "zuse_z3") {
      const raw = Number(number(memory[c.watch]));
      const exponent = (raw >> 14) & 127;
      answer =
        raw === 0 && s.cycles < 3
          ? "—"
          : Number(
              (
                (1 + (raw & 16383) / 16384) *
                2 ** (exponent >= 64 ? exponent - 128 : exponent)
              ).toPrecision(5),
            );
    }
    put("answer", answer);
    $("memory").replaceChildren(
      ...memory.map((word, i) => {
        const button = document.createElement("button");
        button.textContent = i + " · " + word.toUpperCase();
        button.onclick = () => {
          $("address").value = i;
          select();
          $("word").focus();
        };
        return button;
      }),
    );
  }
  if (c.deck) {
    put("cards", s.cards.length);
    put(
      "stack",
      s.cards.map((row) => row.join("   ")).join("\n") || "No cards yet",
    );
  }
  if (c.orders) {
    put("ac", BigInt.asIntN(40, number(s.acc)).toString());
    put("mq", BigInt.asIntN(40, number(s.acc) >> 40n).toString());
    if (s.memory) readPair();
  }
  draw(s);
  trace(s.history);
  if (s.runnerError) throw Error(s.runnerError);
  if (running) timer = setTimeout(() => request("STATE"), 100);
}
async function request(action, fields = {}) {
  clearTimeout(timer);
  put("error", "");
  try {
    const r = await fetch("/api/control", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action, ...fields }),
    });
    const s = await r.json();
    if (!r.ok) throw Error(s.error);
    if (c.tape && action === "RESET") $("source").value = c.tape.join(" ");
    if (c.deck && ["RESET", "DECK"].includes(action))
      $("address").value = action === "DECK" ? 28 : c.watch;
    render(s);
  } catch (e) {
    put("error", e.message);
  }
}
$("run").onclick = () => request("RUN", { value: !running });
$("step").onclick = () => request("STEP");
$("reset").onclick = () => request("RESET");
$("edit").onsubmit = (e) => {
  e.preventDefault();
  request("PUT", {
    address: Number($("address").value),
    word: $("word").value,
  });
};

const g = $("face").getContext("2d");
g.scale(2, 2);
function box(x, y, w, h, color) {
  g.fillStyle = color;
  g.fillRect(x, y, w, h);
}
function dot(x, y, r, color, glow = 0) {
  g.shadowBlur = glow;
  g.shadowColor = color;
  g.fillStyle = color;
  g.beginPath();
  g.arc(x, y, r, 0, 2 * Math.PI);
  g.fill();
  g.shadowBlur = 0;
}
function label(text, x, y, size = 13, color = "#e0d8bb") {
  g.font = size + "px monospace";
  g.fillStyle = color;
  g.textAlign = "center";
  g.fillText(text, x, y);
}
function lamp(x, y, on, r = 7) {
  dot(x, y, r + 3, "#080d0c");
  dot(x, y, r + 1, "#776f59");
  dot(x, y, r, on ? "#ffb33c" : "#3d392f", on ? 18 : 0);
  dot(x - 2, y - 2, r * 0.4, on ? "#fff6be" : "#685e4c");
}
function bank(title, hex, y, n) {
  label(title, 320, y);
  const row = bits(hex, n);
  const pitch = Math.min(33, 555 / n);
  for (let i = 0; i < n; i++) {
    const x = 320 + (i - (n - 1) / 2) * pitch;
    lamp(x, y + 25, row[i] === "1", Math.min(8, pitch * 0.31));
    if ((n - 1 - i) % 4 === 0) label(n - 1 - i, x, y + 50, 11, "#bab8a6");
  }
}
function reels() {
  for (const x of [170, 470]) {
    dot(x, 79, 69, "#090e0d");
    dot(x, 79, 65, "#b8b8a9");
    dot(x, 79, 59, "#888c83");
    for (let i = 0; i < 6; i++) {
      const a = (i * Math.PI) / 3;
      dot(x + 39 * Math.cos(a), 79 + 39 * Math.sin(a), 14, "#392c21");
    }
    dot(x, 79, 20, "#dbd6c1");
    dot(x, 79, 9, "#242620");
  }
}
function wheels(hex, y, n) {
  const pitch = Math.min(40, 548 / n);
  [...hex.padStart(n, "0")].forEach((digit, j) => {
    const x = 320 + (j - (n - 1) / 2) * pitch;
    box(x - pitch / 2 + 1, y - 27, pitch - 2, 49, "#ebe2ca");
    label(digit, x, y + 8, Math.min(30, pitch * 1.1), "#222824");
  });
}
function tube(s) {
  dot(192, 147, 141, "#677268");
  dot(192, 147, 136, "#0a100e");
  dot(192, 147, 126, "#0e3229");
  if (c.fmt === "tube") {
    memory.forEach((word, y) =>
      [...bits(word, 32)].reverse().forEach((b, x) => {
        box(
          106 + x * 5.45,
          69 + y * 5,
          b === "1" ? 4 : 1.5,
          2,
          b === "1" ? "#acffb8" : "#55a782",
        );
      }),
    );
    label("STORE   /   32 × 32", 479, 72);
    label("LINE 27", 479, 135);
    label(format(memory[27]), 479, 184, 42, "#a8f4af");
    label("LOW BIT AT LEFT", 479, 244);
  } else {
    for (let j = -3; j <= 3; j++) {
      const span = Math.sqrt(125 ** 2 - (30 * j) ** 2);
      box(192 - span, 147 + 30 * j, 2 * span, 1, "#265140");
      box(192 + 30 * j, 147 - span, 1, span * 2, "#265140");
    }
    const signed = (w) => (w > 32767 ? w - 65535 : w);
    for (const [x, y] of s.points) {
      dot(192 + signed(x) / 390, 147 - signed(y) / 390, 1.1, "#afffb2", 3);
    }
    label("POINTS DRAWN", 477, 86);
    label(s.points.length, 477, 150, 40, "#a8f4af");
    label("± A × X²", 477, 208, 21);
  }
}
function draw(s) {
  box(0, 0, 640, 295, "#18231f");
  for (const x of [15, 625])
    for (const y of [15, 280]) {
      dot(x, y, 5, "#858776");
      box(x - 4, y, 8, 1, "#2a342e");
    }
  switch (c.fmt) {
    case "tube":
    case "scope":
      tube(s);
      break;
    case "film":
      box(32, 25, 576, 89, "#463828");
      for (let j = 0; j < 24; j++)
        for (const y of [32, 99]) box(40 + j * 24, y, 9, 8, "#c4b593");
      for (let j = 0; j < 4; j++) {
        box(36 + j * 144, 45, 136, 49, j === s.pc ? "#b79b63" : "#8a764f");
        [...bits(memory[j], 16)].forEach((bit, k) => {
          if (bit === "1")
            dot(
              52 + j * 144 + (k % 8) * 15,
              59 + 20 * Math.floor(k / 8),
              5,
              "#1b211b",
            );
        });
      }
      bank("SIGN    /    EXPONENT    /    FRACTION", s.acc, 148, 22);
      label("RESULT     " + $("answer").textContent, 320, 258, 25);
      break;
    case "ledger":
      box(65, 0, 510, 295, "#e9dfc1");
      label("S H O P   O R D E R S", 320, 44, 19, "#753d2d");
      ["SHOP  01", "SHOP  02", "PACKED", "BALANCE"].forEach((item, i) => {
        box(93, 102 + i * 48, 454, 1, "#aba089");
        label(item, 190, 92 + i * 48, 18, "#343a33");
        label(format(memory[10 + i]), 465, 92 + i * 48, 20, "#343a33");
      });
      break;
    case "printer":
      box(79, 0, 482, 295, "#eee3c7");
      for (let i = 0; i < 15; i++)
        for (const x of [94, 546]) dot(x, 10 + i * 20, 5, "#202c24");
      label("N       SQUARE     DIFFERENCE", 320, 32, 17, "#8b442a");
      (s.paper || "   Awaiting first character")
        .split("\n")
        .slice(-8)
        .forEach((line, j) => label(line, 320, 64 + 29 * j, 21, "#2a3530"));
      break;
    case "tape":
      box(0, 54, 640, 150, "#dec486");
      memory.slice(0, 12).forEach((word, i) => {
        const x = 45 + 50 * i;
        label(i, x, 37);
        dot(x, 137, 4, "#332c20");
        [...bits(word, 5)].forEach((bit, j) => {
          if (bit === "1")
            dot(x, 72 + j * 24 + (j >= 3 ? 12 : 0), 9, "#18231f");
        });
      });
      box(42 + 50 * Math.min(11, s.pc), 46, 5, 166, "#b74229");
      label("FRAMES READ    " + format(s.acc), 320, 256, 21);
      break;
    case "patch":
      for (let i = 1; i <= 3; i++) {
        const x = 70 + (i - 1) * 192;
        box(x, 19, 158, 251, "#39453f");
        label("ACC.  0" + i, x + 79, 47);
        [...memory[i].padStart(10, "0")].forEach((digit, j) => {
          label(digit, x + 18 + 30 * (j % 5), 85 + 37 * Math.floor(j / 5), 23);
        });
        for (let j = 0; j < 4; j++)
          lamp(
            x + 27 + 34 * j,
            161,
            j === 0
              ? memory[i] !== "0"
              : (Number.parseInt(memory[i].slice(-1), 16) & (1 << (j - 1))) !==
                  0,
          );
      }
      for (const [x, y, color] of [
        [149, 341, "#cd6943"],
        [533, 149, "#c9b675"],
      ]) {
        g.strokeStyle = color;
        g.lineWidth = 6;
        g.beginPath();
        g.moveTo(x, 191);
        g.bezierCurveTo(x, 280, y, 280, y, 191);
        g.stroke();
      }
      break;
    case "decimal":
    case "drum":
      if (c.deck && s.cards.length) {
        const card = s.cards.at(-1);
        box(38, 26, 564, 243, "#e9d9ac");
        label(
          "CARD  " + s.cards.length + "    /    NUMERIC FIELDS  01 – 20",
          320,
          54,
          15,
          "#664931",
        );
        [...card.join("")].forEach((digit, i) => {
          const x = 67 + i * 25 + (i >= 10 ? 30 : 0);
          label(digit, x, 85, 20, "#382f22");
          for (let d = 0; d <= 9; d++) {
            const y = 108 + d * 15;
            if (d === Number(digit)) box(x - 5, y - 9, 10, 13, "#18231f");
            else label(d, x, y, 11, "#8c754c");
          }
        });
        break;
      }
      if (c.id === "univac_i") reels();
      else if (c.fmt === "drum") {
        label("DRUM   /   50 WORD TIMES", 320, 43);
        for (let i = 0; i < 50; i++)
          box(
            48 + 11 * i,
            74,
            7,
            i % 5 === 0 ? 53 : 36,
            i === s.cycles % 50 ? "#ffbb50" : "#858e78",
          );
      } else {
        label("SENDING COUNTERS   /   01 + 02", 320, 47);
        label(memory[65] + "      +      " + memory[66], 320, 106, 34);
      }
      label("DECIMAL REGISTER", 320, 178);
      wheels(s.acc.slice(-c.width / 4), 229, c.width / 4);
      break;
    case "bline":
      for (const [i, reg] of ["B", "A"].entries()) {
        const x = 166 + 308 * i;
        dot(x, 146, 126, "#6f7769");
        dot(x, 146, 120, "#0a100e");
        dot(x, 146, 109, "#0e3229");
        const raw = number(s.acc);
        const value = i ? raw & ((1n << 40n) - 1n) : raw >> 40n;
        label(reg + "  REGISTER", x, 95, 16, "#9dd88d");
        [...bits(value.toString(16), i ? 40 : 10)]
          .reverse()
          .forEach((bit, j) => {
            box(
              x - 79 + (j % 20) * 8,
              135 + Math.floor(j / 20) * 16,
              bit === "1" ? 6 : 2,
              4,
              "#9cfcac",
            );
          });
        label(value.toString(), x, 202, 25, "#9cfcac");
      }
      break;
    case "four":
      label("SOURCE I       SOURCE II       RESULT         NEXT", 320, 39, 16);
      [0, 3].forEach((loc, row) => {
        const value = number(memory[loc]);
        label(loc, 42, 84 + row * 56, 18, "#ffcf79");
        for (let j = 0; j < 4; j++) {
          const x = 75 + j * 141,
            y = 57 + row * 56;
          box(x, y, 127, 42, "#0c1511");
          label(
            String(Number((value >> BigInt(30 - 10 * j)) & 1023n)).padStart(
              4,
              "0",
            ),
            x + 64,
            y + 29,
            23,
          );
        }
      });
      bank("ARITHMETIC OUTPUT", s.acc, 201, 44);
      break;
    case "indexed":
      bank("INSTRUCTION COUNTER", s.pc.toString(16), 35, 15);
      bank("ACCUMULATOR", s.acc, 122, 36);
      [1, 2, 4].forEach((tag, j) => {
        const x = 120 + j * 200;
        label("INDEX " + tag, x, 207);
        const xr = number(s.acc) >> BigInt(36 + 15 * j);
        [...bits(xr.toString(16), 15)].forEach((b, i) =>
          lamp(x - 84 + i * 12, 237, b === "1", 3),
        );
      });
      break;
    default:
      if (c.orders)
        bank(
          "MULTIPLIER / QUOTIENT",
          (number(s.acc) >> 40n).toString(16),
          35,
          40,
        );
      else bank("ORDER", s.pc.toString(16), 35, 12);
      bank("ACCUMULATOR", s.acc, 122, c.width);
      if (c.id === "ias_machine") {
        label("INSTRUCTION PAIR   /   WORD " + (s.pc >> 1), 320, 210);
        const halves = bits(memory[s.pc >> 1] || "0", 40);
        for (let i = 0; i < 40; i++)
          lamp(50 + i * 13 + (i >= 20 ? 32 : 0), 238, halves[i] === "1", 4);
        label(
          s.pc % 2 ? "RIGHT" : "LEFT",
          s.pc % 2 ? 463 : 175,
          271,
          12,
          "#ffbe66",
        );
      } else bank("STORE   /   " + c.watch, memory[c.watch], 210, c.width);
  }
}
function trace(rows) {
  const ctx = $("wave").getContext("2d");
  const w = $("wave").clientWidth,
    h = $("wave").clientHeight;
  ctx.setTransform(2100 / w, 0, 0, 204 / h, 0, 0);
  ctx.clearRect(0, 0, w, h);
  put("length", rows.length + " steps captured");
  const dx = (w - 100) / Math.max(1, rows.length);
  ["Order 0", "Display 0", "Display 1", "Stop"].forEach((name, j) => {
    const y = ((j + 1) * h) / 4 - 5;
    ctx.font = "12px monospace";
    ctx.fillStyle = "#eedfc3";
    ctx.fillText(name, 13, y - 2);
    ctx.beginPath();
    rows.forEach(([pc, word, stop], i) => {
      const bit = [
        pc % 2,
        Number(number(word) & 1n),
        Number((number(word) >> 1n) & 1n),
        stop,
      ][j];
      const x = 90 + i * dx;
      ctx.fillStyle = "#ffffff16";
      ctx.fillRect(x, 0, 1, h);
      ctx.lineTo(x, y - bit * 13);
      ctx.lineTo(x + dx, y - bit * 13);
    });
    ctx.lineWidth = 1.8;
    ctx.strokeStyle = j === 3 ? "#ffbb63" : "#99dec2";
    ctx.stroke();
  });
}
await request("STATE");
