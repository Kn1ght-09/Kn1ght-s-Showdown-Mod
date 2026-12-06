// ============================================================
//  PSFX: Pokémon Showdown Visual Mod (combined)
//  Part 1: terrain + weather effects (drawn behind the Pokémon)
//  Part 2: choosing-phase cinematic camera (front view off by default)
//  Part 3: hover damage calc (replaces Showdown's move tooltip) + turn counters + KO glow
//  Part 4: speed-order badges + type-animated move buttons
//  Part 5: trainer rank badges (Poke Ball -> Great -> Ultra -> Master -> Champion)
// ============================================================

// ======================= PART 1: EFFECTS =======================
(() => {
  try { window.PSFXAutoTrigger?.stop?.(); } catch {}
  try { window.PSFXAuto?.stop?.(); } catch {}

  document.querySelectorAll(".psfx-auto-bg, .psfx-auto-canvas").forEach(el => el.remove());
  document.getElementById("psfx-complete-style")?.remove();
  document.getElementById("psfx-layer-fix")?.remove();

  const state = { terrain: "none", weather: "none", trickRoom: false };
  const scenes = new Set();
  let processedLogText = new WeakMap();
  let stopped = false;
  let stateApi = false;      // true when we can read weather/terrain straight from the battle object
  let manualUntil = 0;       // pauses auto-sync after you call PSFXAuto.terrain()/weather() by hand
  const getActiveRoom = () => window.PS?.room || window.PS?.curRoom || null;
  let lastBattleRef = getActiveRoom()?.battle || null;
  let lastRoomId = getActiveRoom()?.id || null;
  let animationFrame = 0;
  let stateTimer = 0;

  // The battle that belongs to the scene you're actually looking at (more reliable than app.curRoom,
  // which can point at a stale room after the first battle).
  function currentBattle() {
    const ps = window.PS;
    const scene = [...document.querySelectorAll(".innerbattle")].find(s => s.offsetParent !== null);
    if (ps?.rooms && scene) {
      for (const r of Object.values(ps.rooms)) {
        const el = r?.el || r?.$el?.[0];
        if (r?.battle && el?.contains?.(scene)) return r.battle;
      }
    }
    return getActiveRoom()?.battle || null;
  }

  function resetForBattle(reason) {
    state.terrain = "none";
    state.weather = "none";
    state.trickRoom = false;
    processedLogText = new WeakMap();
    scenes.forEach(updateBackground);
    scenes.forEach(scene => {
      const data = scene._psfx;
      if (data?.ctx && data.canvas) {
        data.ctx.clearRect(0, 0, data.canvas.width, data.canvas.height);
      }
    });
    console.log("[PSFX] Reset effects:", reason);
  }

  function checkBattleTransition() {
    const room = getActiveRoom();
    const battleRef = currentBattle();
    const roomId = room?.id || null;
    const changed =
      (lastRoomId !== null && roomId !== lastRoomId) ||
      (lastBattleRef && battleRef && lastBattleRef !== battleRef);

    if (changed) {
      resetForBattle("battle changed");
      console.log("[PSFX] New battle detected. Scenes on page:", document.querySelectorAll(".innerbattle").length);
    }
    lastBattleRef = battleRef;
    lastRoomId = roomId;
  }

  const terrainGlow = {
    electric: "radial-gradient(ellipse at 50% 85%, rgba(255,220,40,.62), transparent 72%)",
    grassy: "linear-gradient(180deg, rgba(25,210,65,.13), rgba(25,220,70,.19)), radial-gradient(ellipse at 50% 95%, rgba(30,235,75,.42), transparent 75%)",
    psychic: "linear-gradient(180deg, rgba(125,35,205,.13), rgba(175,65,255,.16)), radial-gradient(ellipse at 50% 75%, rgba(190,70,255,.40), transparent 75%)",
    misty: "radial-gradient(ellipse at 50% 85%, rgba(255,100,190,.55), transparent 75%)",
  };

  const weatherGlow = {
    rain: "linear-gradient(180deg, rgba(45,100,190,.18), rgba(30,70,145,.05))",
    sun: "radial-gradient(ellipse at 50% 5%, rgba(255,220,90,.36), transparent 75%)",
    sand: "linear-gradient(180deg, rgba(210,160,80,.13), rgba(190,135,55,.18))",
    snow: "linear-gradient(180deg, rgba(190,225,255,.2), rgba(210,235,255,.08))",
    storm: "linear-gradient(180deg, rgba(55,75,115,.24), rgba(35,55,95,.1))"
  };

  // NOTE: no z-index / position overrides on Showdown's own elements (backdrop, sprites, HP bars).
  // Our two layers are inserted right after the backdrop, so DOM order alone keeps them
  // behind the Pokémon.
  const style = document.createElement("style");
  style.id = "psfx-complete-style";
  style.textContent = `
    .innerbattle { overflow: hidden !important; }

    .innerbattle .psfx-auto-bg,
    .innerbattle .psfx-auto-canvas {
      position: absolute !important;
      left: 0 !important;
      top: 0 !important;
      width: 100% !important;
      height: 100% !important;
      pointer-events: none !important;
      overflow: hidden !important;
    }

    /* Showdown's own weather/terrain layers are always hidden while the mod runs, so they can never
       cover ours (they still exist in the page, which is how we detect what's active). */
    .innerbattle .weather,
    .innerbattle .terrain,
    .innerbattle .battle-weather,
    .innerbattle .battle-terrain,
    .innerbattle .terrain-layer,
    .innerbattle .weather-layer {
      opacity: 0 !important;
      visibility: hidden !important;
      pointer-events: none !important;
    }

    .innerbattle .psfx-status-overlay {
      position: absolute !important;
      left: 7px !important;
      top: 7px !important;
      z-index: 10000 !important;
      display: flex !important;
      flex-direction: column !important;
      gap: 3px !important;
      max-width: 190px !important;
      padding: 5px 7px !important;
      border: 1px solid rgba(220,230,255,.28) !important;
      border-radius: 6px !important;
      background: rgba(12,15,27,.72) !important;
      color: #fff !important;
      font: 11px/1.25 Arial, sans-serif !important;
      text-shadow: 0 1px 2px #000 !important;
      pointer-events: none !important;
      white-space: nowrap !important;
    }
    .innerbattle .psfx-status-overlay:empty { display: none !important; }
    .innerbattle .psfx-status-line { opacity: .96 !important; }
  `;
  document.head.appendChild(style);

  function updateBackground(scene) {
    const bg = scene.querySelector(".psfx-auto-bg");
    if (!bg) return;

    const layers = [];
    if (state.weather !== "none" && weatherGlow[state.weather]) {
      layers.push(weatherGlow[state.weather]);
    }
    if (state.terrain !== "none" && terrainGlow[state.terrain]) {
      layers.push(terrainGlow[state.terrain]);
    }

    bg.style.background = layers.length ? layers.join(", ") : "transparent";
    scene.classList.toggle("psfx-custom-field-active", state.terrain !== "none" || state.weather !== "none" || state.trickRoom);
  }

  function setTerrain(name) {
    if (state.terrain === name) return;
    state.terrain = name;
    scenes.forEach(updateBackground);
    console.log("[PSFX] Terrain:", name);
  }

  function setTrickRoom(active) {
    const next = !!active;
    if (state.trickRoom === next) return;
    state.trickRoom = next;
    scenes.forEach(updateBackground);
    console.log("[PSFX] Trick Room:", next ? "active" : "inactive");
  }

  function setWeather(name) {
    if (state.weather === name) return;
    state.weather = name;
    scenes.forEach(updateBackground);
    console.log("[PSFX] Weather:", name);
  }

  function layersAlive(scene) {
    const d = scene._psfx;
    return !!d && d.bg.isConnected && d.canvas.isConnected && scene.contains(d.canvas);
  }

  // Showdown can add its backdrop AFTER we attach our layers (battle loading), which would put
  // the opaque backdrop on top of them. Keep them directly after the backdrop at all times.
  function ensureOrder(scene) {
    const d = scene._psfx;
    if (!d) return;
    const backdrop = scene.querySelector(":scope > .backdrop");
    if (!backdrop) return;
    if (backdrop.nextElementSibling !== d.bg || d.bg.nextElementSibling !== d.canvas) {
      backdrop.after(d.bg);
      d.bg.after(d.canvas);
    }
  }

  function setupScene(scene) {
    if (layersAlive(scene)) {
      scenes.add(scene);
      return;
    }

    scene.querySelectorAll(".psfx-auto-bg, .psfx-auto-canvas").forEach(el => el.remove());
    if (getComputedStyle(scene).position === "static") scene.style.position = "relative";

    const bg = document.createElement("div");
    bg.className = "psfx-auto-bg";

    const canvas = document.createElement("canvas");
    canvas.className = "psfx-auto-canvas";

    const backdrop = scene.querySelector(":scope > .backdrop") || scene.querySelector(".backdrop");
    if (backdrop) {
      backdrop.after(bg);
      bg.after(canvas);
    } else {
      scene.prepend(bg, canvas);
    }

    const ctx = canvas.getContext("2d");
    const particles = Array.from({ length: 64 }, () => ({
      x: Math.random(),
      y: Math.random(),
      size: 1 + Math.random() * 3,
      speed: 0.15 + Math.random() * 0.8,
      drift: (Math.random() - 0.5) * 0.5,
      phase: Math.random() * Math.PI * 2
    }));

    scene._psfx = { bg, canvas, ctx, particles, width: 0, height: 0 };
    scenes.add(scene);
    updateBackground(scene);
  }

  function setupAllScenes() {
    document.querySelectorAll(".innerbattle").forEach(setupScene);
  }

  function pseudoEntries(b) {
    const out = [];
    if (Array.isArray(b?.pseudoWeather)) out.push(...b.pseudoWeather.map(entry => ({ entry, side: null })));
    else if (b?.pseudoWeather && typeof b.pseudoWeather === "object") {
      for (const [id, value] of Object.entries(b.pseudoWeather)) {
        out.push({ entry: Array.isArray(value) ? [id, ...value] : { id, ...(value && typeof value === "object" ? value : {}) }, side: null });
      }
    }
    for (const side of (Array.isArray(b?.sides) ? b.sides : [])) {
      const conditions = side?.sideConditions;
      if (Array.isArray(conditions)) {
        for (const entry of conditions) out.push({ entry, side });
      } else if (conditions && typeof conditions === "object") {
        for (const [id, value] of Object.entries(conditions)) out.push({ entry: Array.isArray(value) ? [id, ...value] : { id, ...(value || {}) }, side });
      }
    }
    return out;
  }

  function conditionInfo(entry) {
    let id = "";
    let turns = null;
    if (Array.isArray(entry)) {
      id = String(entry[0] || "");
      if (Number.isFinite(Number(entry[1]))) turns = Number(entry[1]);
    } else if (entry && typeof entry === "object") {
      id = String(entry.id || entry.name || entry.effect || "");
      const n = entry.turnsLeft ?? entry.duration ?? entry.turns;
      if (Number.isFinite(Number(n))) turns = Number(n);
    } else if (typeof entry === "string") id = entry;
    return { id: id.toLowerCase().replace(/[^a-z]/g, ""), turns };
  }

  function statusLines(b) {
    if (!b) return [];
    const lines = [];
    const add = (label, turns) => {
      if (Number.isFinite(turns) && turns >= 0) lines.push(`${label}: ${Math.ceil(turns)} turn${Math.ceil(turns) === 1 ? "" : "s"}`);
      else lines.push(label);
    };
    const weather = weatherFromId(b.weather || b.field?.weather || "");
    if (weather !== "none") {
      const time = Number(b.weatherTimeLeft ?? b.weatherDuration ?? NaN);
      add(({rain:"Rain", sun:"Harsh Sunlight", sand:"Sandstorm", snow:"Snow", storm:"Strong Winds"})[weather] || weather, time);
    }
    for (const { entry, side } of pseudoEntries(b)) {
      const info = conditionInfo(entry);
      if (!info.id) continue;
      const terrain = terrainFromName(info.id);
      if (terrain && terrain !== "trickroom") {
        const label = ({electric:"Electric Terrain", grassy:"Grassy Terrain", psychic:"Psychic Terrain", misty:"Misty Terrain"})[terrain];
        if (label) add(label, info.turns);
      } else if (info.id.includes("trickroom")) {
        add("Trick Room", info.turns);
      } else if (info.id.includes("tailwind")) {
        const sideName = side?.name || (side?.n === 0 ? "Your side" : side?.n === 1 ? "Opponent" : "Side");
        add(`Tailwind (${sideName})`, info.turns);
      }
    }
    // Fallback to the state we have already detected when Showdown's internal object
    // doesn't expose duration metadata in this build.
    const labels = {
      rain: "Rain", sun: "Harsh Sunlight", sand: "Sandstorm", snow: "Snow", storm: "Strong Winds"
    };
    if (state.weather !== "none" && !lines.some(x => /^(Rain|Harsh Sunlight|Sandstorm|Snow|Strong Winds)/.test(x))) {
      add(labels[state.weather] || state.weather, null);
    }
    const terrainLabels = { electric: "Electric Terrain", grassy: "Grassy Terrain", psychic: "Psychic Terrain", misty: "Misty Terrain" };
    if (state.terrain !== "none" && !lines.some(x => x.includes("Terrain"))) add(terrainLabels[state.terrain] || state.terrain, null);
    if (state.trickRoom && !lines.some(x => x.startsWith("Trick Room"))) add("Trick Room", null);
    // Avoid duplicates when Showdown exposes the same condition through more than one API shape.
    return [...new Set(lines)].slice(0, 8);
  }

  function updateStatusOverlay() {
    const scene = [...document.querySelectorAll(".innerbattle")].find(s => s.offsetParent !== null);
    if (!scene) return;
    let overlay = scene.querySelector(":scope > .psfx-status-overlay");
    if (!overlay) {
      overlay = document.createElement("div");
      overlay.className = "psfx-status-overlay";
      scene.appendChild(overlay);
    }
    // Keep it above every battle layer and outside camera transforms.
    if (overlay.parentElement !== scene) scene.appendChild(overlay);
    overlay.style.setProperty("position", "absolute", "important");
    overlay.style.setProperty("z-index", "2147483647", "important");
    overlay.style.setProperty("left", "7px", "important");
    overlay.style.setProperty("top", "7px", "important");
    const lines = statusLines(currentBattle());
    overlay.replaceChildren(...lines.map(line => {
      const row = document.createElement("div");
      row.className = "psfx-status-line";
      row.textContent = line;
      return row;
    }));
    // Don't use :empty to hide the indicator container if Showdown temporarily exposes no state.
    overlay.style.setProperty("display", lines.length ? "flex" : "none", "important");
  }

  function drawTerrain(scene, ctx, w, h, particles, t) {
    const type = state.terrain;
    if (type === "none" && !state.trickRoom) return;

    // Trick Room is a separate field condition, not a terrain. Draw it without
    // replacing the active terrain, so weather + Grassy/Psychic/etc. can coexist.
    if (state.trickRoom || type === "trickroom") {
      ctx.save();
      const cell = Math.max(34, Math.min(52, w / 17));
      const offset = (t * 0.006) % cell;
      const blend = (a, b, f) => Math.round(a + (b - a) * f);
      for (let y = -cell; y < h + cell; y += cell) {
        for (let x = -cell; x < w + cell; x += cell) {
          // Slowly cycle each filled tile between cool silver and vivid pink.
          const wave = 0.5 + 0.5 * Math.sin(t * 0.00022 + (x / cell + y / cell) * 0.22);
          const r = blend(190, 255, wave);
          const g = blend(202, 115, wave);
          const b = blend(218, 180, wave);
          ctx.fillStyle = `rgba(${r},${g},${b},${0.23 + wave * 0.12})`;
          ctx.fillRect(x + offset, y + offset * 0.55, cell - 1, cell - 1);
          ctx.strokeStyle = `rgba(${blend(215,255,wave)},${blend(225,150,wave)},${blend(238,205,wave)},0.82)`;
          ctx.lineWidth = 1.5;
          ctx.strokeRect(x + offset, y + offset * 0.55, cell - 1, cell - 1);
        }
      }
      ctx.restore();
    }

    if (type === "none" || type === "trickroom") return;

    if (type === "grassy") {
      ctx.fillStyle = "rgba(35,205,65,.12)";
      ctx.fillRect(0, 0, w, h);
      const ground = h * 0.82;
      const band = ctx.createLinearGradient(0, ground, 0, h);
      band.addColorStop(0, "rgba(30,220,65,0.08)");
      band.addColorStop(0.35, "rgba(25,190,55,0.28)");
      band.addColorStop(1, "rgba(12,105,35,0.46)");
      ctx.fillStyle = band;
      ctx.fillRect(0, ground, w, h - ground);
      ctx.save();
      ctx.lineWidth = 2;
      for (let x = -4; x < w + 8; x += 7) {
        const sway = Math.sin(t * 0.0018 + x * 0.075) * 5;
        const height = 8 + (Math.sin(x * 0.21) + 1) * 8;
        ctx.strokeStyle = (x % 3 === 0) ? "rgba(70,255,95,.92)" : "rgba(35,205,70,.86)";
        ctx.beginPath();
        ctx.moveTo(x, h + 1);
        ctx.quadraticCurveTo(x + sway * 0.3, h - height * 0.55, x + sway, h - height);
        ctx.stroke();
      }
      ctx.restore();
    }

    if (type === "psychic") {
      ctx.save();
      for (let i = 0; i < 24; i++) {
        const phase = t * 0.00035 + i * 2.399;
        const x = ((i * 0.61803398875 + t * 0.000018) % 1) * w;
        const y = ((i * 0.38196601125 + t * 0.000025) % 1) * h;
        const size = 5 + (i % 4) * 2;
        const bob = Math.sin(phase) * 9;

        ctx.save();
        ctx.translate(x, y + bob);
        ctx.rotate(phase * 0.7);
        ctx.fillStyle = `rgba(160,65,255,${0.28 + 0.22 * (0.5 + 0.5 * Math.sin(phase))})`;
        ctx.strokeStyle = "rgba(225,175,255,.88)";
        ctx.lineWidth = 1.2;
        ctx.shadowColor = "#b34cff";
        ctx.shadowBlur = 8;
        ctx.fillRect(-size / 2, -size / 2, size, size);
        ctx.strokeRect(-size / 2, -size / 2, size, size);
        ctx.restore();
      }
      ctx.restore();
    }

    particles.forEach(p => {
      const x = ((p.x + t * p.drift * 0.0001) % 1 + 1) % 1 * w;
      const y = ((p.y - t * p.speed * 0.000035) % 1 + 1) % 1 * h;
      const pulse = 0.5 + 0.5 * Math.sin(t * 0.002 + p.phase);

      ctx.save();

      if (type === "electric") {
        ctx.fillStyle = `rgba(255,235,65,${0.25 + pulse * 0.65})`;
        ctx.shadowColor = "#ffe34d";
        ctx.shadowBlur = 7;
        ctx.fillRect(x, y, p.size * 1.8, p.size * 1.8);
      } else if (type === "grassy") {
        ctx.translate(x, y);
        ctx.rotate(Math.sin(t * 0.001 + p.phase));
        ctx.fillStyle = `rgba(55,255,85,${0.55 + pulse * 0.4})`;
        ctx.beginPath();
        ctx.ellipse(0, 0, p.size * 2.1, p.size * 0.9, 0, 0, Math.PI * 2);
        ctx.fill();
      } else if (type === "psychic") {
        ctx.strokeStyle = `rgba(225,130,255,${0.3 + pulse * 0.5})`;
        ctx.lineWidth = 1.5;
        ctx.beginPath();
        ctx.arc(x, y, p.size * (1 + pulse), 0, Math.PI * 2);
        ctx.stroke();
      } else if (type === "misty") {
        ctx.fillStyle = `rgba(255,180,225,${0.16 + pulse * 0.25})`;
        ctx.beginPath();
        ctx.arc(x, y, p.size * 2.2, 0, Math.PI * 2);
        ctx.fill();
      }

      ctx.restore();
    });
  }

  function drawWeather(ctx, w, h, particles, t) {
    const type = state.weather;
    if (type === "none") return;

    // Weather is intentionally painted after terrain: this subtle full-scene wash
    // makes the active weather read above (rather than underneath) the terrain pattern.
    ctx.save();
    const wash = {
      rain: "rgba(45,100,190,0.10)",
      sun: "rgba(255,220,90,0.09)",
      sand: "rgba(205,155,80,0.10)",
      snow: "rgba(195,225,255,0.12)",
      storm: "rgba(55,75,115,0.14)"
    }[type];
    if (wash) { ctx.fillStyle = wash; ctx.fillRect(0, 0, w, h); }
    ctx.restore();

    if (type === "sun") {
      const cx = w * 0.5;
      const cy = h * 0.12;

      ctx.save();
      ctx.strokeStyle = "rgba(255,220,95,.17)";
      ctx.lineWidth = 2;

      for (let i = 0; i < 14; i++) {
        const a = i * Math.PI / 7 + t * 0.00003;
        ctx.beginPath();
        ctx.moveTo(cx + Math.cos(a) * 20, cy + Math.sin(a) * 20);
        ctx.lineTo(cx + Math.cos(a) * w * 0.65, cy + Math.sin(a) * h * 0.8);
        ctx.stroke();
      }

      ctx.restore();
    }

    particles.forEach(p => {
      const x = ((p.x * w + t * p.drift * 0.05) % w + w) % w;
      const y = ((p.y * h + t * p.speed * 0.045) % h + h) % h;

      ctx.save();

      if (type === "rain") {
        ctx.strokeStyle = "rgba(115,185,255,.7)";
        ctx.lineWidth = 1.3;
        ctx.beginPath();
        ctx.moveTo(x, y);
        ctx.lineTo(x - 5, y + 13);
        ctx.stroke();
      } else if (type === "snow") {
        ctx.fillStyle = "rgba(245,250,255,.85)";
        ctx.beginPath();
        ctx.arc(x, y, p.size * 0.8, 0, Math.PI * 2);
        ctx.fill();
      } else if (type === "sand") {
        ctx.fillStyle = "rgba(235,190,115,.55)";
        ctx.fillRect(x, y, p.size * 2, 1.5);
      } else if (type === "sun") {
        ctx.fillStyle = "rgba(255,220,100,.65)";
        ctx.beginPath();
        ctx.arc(x, y, p.size * 0.7, 0, Math.PI * 2);
        ctx.fill();
      } else if (type === "storm") {
        ctx.strokeStyle = "rgba(155,195,255,.5)";
        ctx.lineWidth = 1.4;
        ctx.beginPath();
        ctx.moveTo(x, y);
        ctx.lineTo(x + 18 + p.speed * 12, y - 2);
        ctx.stroke();
      }

      ctx.restore();
    });
  }

  function render(time) {
    if (stopped) return;

    if (document.hidden) {
      animationFrame = requestAnimationFrame(render);
      return;
    }

    for (const scene of [...scenes]) {
      if (!scene.isConnected) {
        scenes.delete(scene);
        continue;
      }

      if (!layersAlive(scene)) setupScene(scene);
      ensureOrder(scene);

      // old battle rooms stay in the page hidden; don't waste time drawing into them
      if (scene.offsetParent === null) continue;

      const data = scene._psfx;
      if (!data) continue;

      // layout size (not getBoundingClientRect), so Showdown's scaling and the camera transforms don't matter
      const w = Math.max(1, scene.clientWidth || 640);
      const h = Math.max(1, scene.clientHeight || 360);

      if (data.width !== w || data.height !== h) {
        data.width = w;
        data.height = h;
        data.canvas.width = w;
        data.canvas.height = h;
      }

      const ctx = data.ctx;
      ctx.clearRect(0, 0, w, h);

      // separate try/catch so an error in one effect can't block the other (or stop the loop)
      try { drawTerrain(scene, ctx, w, h, data.particles, time); }
      catch (err) { if (!data.terrainErr) { data.terrainErr = true; console.warn("[PSFX] terrain draw error:", err); } }
      try { drawWeather(ctx, w, h, data.particles, time); }
      catch (err) { if (!data.weatherErr) { data.weatherErr = true; console.warn("[PSFX] weather draw error:", err); } }
    }

    animationFrame = requestAnimationFrame(render);
  }

  // ---------- PRIMARY detection: read the battle object directly ----------
  function terrainFromName(name) {
    const n = String(name || "").toLowerCase().replace(/[^a-z]/g, "");
    if (n.includes("electricterrain")) return "electric";
    if (n.includes("grassyterrain")) return "grassy";
    if (n.includes("mistyterrain")) return "misty";
    if (n.includes("psychicterrain")) return "psychic";
    if (n.includes("trickroom")) return "trickroom";
    return null;
  }

  // flatten whatever shape an entry has (string, array, object) into names we can match
  function entryNames(entry) {
    if (typeof entry === "string") return [entry];
    if (Array.isArray(entry)) return entry.filter(x => typeof x === "string");
    if (entry && typeof entry === "object") return [entry.id, entry.name, entry.effect].filter(x => typeof x === "string");
    return [];
  }

  function weatherFromId(id) {
    const n = String(id || "").toLowerCase().replace(/[^a-z]/g, "");
    if (!n || n === "none") return "none";
    if (/rain|primordialsea/.test(n)) return "rain";
    if (/sand/.test(n)) return "sand";
    if (/sunny|desolate|sun/.test(n)) return "sun";
    if (/hail|snow/.test(n)) return "snow";
    if (/delta/.test(n)) return "storm";
    return "none";
  }

  function stateFromBattle(b) {
    if (!b) return null;
    // a brand-new battle may not have a weather value yet, so don't require one
    if (!("weather" in b || "pseudoWeather" in b || "terrain" in b || "field" in b)) return null;
    const rawWeather =
      (typeof b.weather === "string" && b.weather) ||
      (typeof b.field?.weather === "string" && b.field.weather) ||
      "";
    let terrain = "none";
    let trick = false;
    const sources = [];
    if (Array.isArray(b.pseudoWeather)) sources.push(...b.pseudoWeather);
    if (typeof b.terrain === "string") sources.push(b.terrain);
    if (b.field && typeof b.field.terrain === "string") sources.push(b.field.terrain);
    for (const entry of sources) {
      for (const name of entryNames(entry)) {
        const t = terrainFromName(name);
        if (t === "trickroom") trick = true;
        else if (t) terrain = t;
      }
    }
    return { weather: weatherFromId(rawWeather), terrain, trickRoom: trick };
  }

  // Read the active weather/terrain from Showdown's own scene elements, e.g.
  // <div class="weather grassyterrainweather">, <div class="weather raindanceweather">.
  // The active battle is read from the current Showdown room.
  function stateFromDom() {
    const scene = [...document.querySelectorAll(".innerbattle")].find(s => s.offsetParent !== null);
    if (!scene) return null;

    let weather = "none";
    let terrain = "none";
    let trick = false;

    scene.querySelectorAll(".weather").forEach(el => {
      el.classList.forEach(cls => {
        if (cls === "weather" || !/weather$/.test(cls)) return;
        const t = terrainFromName(cls);          // check terrains first: "terrain" contains "rain"!
        if (t === "trickroom") trick = true;
        else if (t) terrain = t;
        else {
          const w = weatherFromId(cls.replace(/weather$/, ""));
          if (w !== "none") weather = w;
        }
      });
    });

    return { weather, terrain, trickRoom: trick };
  }

  function pollBattleState() {
    if (stopped) return;
    try {
      checkBattleTransition();
      setupAllScenes();
      scenes.forEach(updateBackground); // re-apply in case Showdown reset the scene's classes
      updateStatusOverlay();

      const b = currentBattle();
      // Merge the battle API with the live scene classes. Some Showdown builds expose
      // Trick Room/terrain in the DOM even when pseudoWeather uses a different shape.
      const battleState = stateFromBattle(b);
      const domState = stateFromDom();
      let s = battleState || domState;
      if (battleState && domState) {
        s = { ...battleState };
        if (s.weather === "none" && domState.weather !== "none") s.weather = domState.weather;
        if (s.terrain === "none" && domState.terrain !== "none") s.terrain = domState.terrain;
        s.trickRoom = !!s.trickRoom || !!domState.trickRoom;
      }
      if (s) {
        stateApi = true; // we have a reliable source, so skip the log-text fallback
        if (performance.now() >= manualUntil) {
          setWeather(s.weather);
          setTerrain(s.terrain === "trickroom" ? "none" : s.terrain);
          setTrickRoom(!!s.trickRoom || s.terrain === "trickroom");
        }
      } else {
        stateApi = false;
        // no battle on screen (lobby / loading): nothing should be active
        if (performance.now() >= manualUntil) {
          setWeather("none");
          setTerrain("none");
          setTrickRoom(false);
        }
      }
    } catch (err) {
      console.warn("[PSFX] state poll error:", err);
    }
    stateTimer = window.setTimeout(pollBattleState, 150);
  }

  // ---------- FALLBACK detection: parse the battle log text (only used if the battle object isn't readable) ----------
  const terrainStart = [
    [/electric current ran across the battlefield|electric terrain|electric surge|terrain became electric|electricity (?:is )?cours(?:ing|ed)|battlefield (?:became|is) electrified/i, "electric"],
    [/grass grew to cover the battlefield|grassy terrain|grassy surge|terrain became grassy|the ground is covered in grass/i, "grassy"],
    [/mist swirled around the battlefield|misty terrain|misty surge|terrain became misty|mist covered the battlefield/i, "misty"],
    [/battlefield got weird|psychic terrain|psychic surge|terrain became psychic|the battlefield is strange/i, "psychic"],
  ];

  const weatherStart = [
    [/started to rain|rain began to fall|heavy rain began to fall|drizzle made it rain|it is raining|rain pours down/i, "rain"],
    [/sandstorm kicked up|sand stream.*sandstorm|sandstorm rages/i, "sand"],
    [/sunlight turned (?:extremely )?harsh|harsh sunlight intensified|drought.*sunlight|sunlight is harsh/i, "sun"],
    [/started to hail|started to snow|snow warning.*snow|hail begins|it is snowing/i, "snow"],
    [/mysterious strong winds are protecting|delta stream.*strong winds|strong winds are protecting/i, "storm"]
  ];

  const terrainEnd = [
    /electricity disappeared from the battlefield/i,
    /grass disappeared from the battlefield/i,
    /mist disappeared from the battlefield/i,
    /weirdness disappeared from the battlefield/i,
  ];

  const weatherEnd = [
    /rain stopped/i,
    /sandstorm subsided/i,
    /(?:extremely )?harsh sunlight faded/i,
    /the sunlight faded/i,
    /snow stopped/i,
    /hail stopped/i,
    /heavy rain has lifted/i,
    /mysterious strong winds have dissipated/i,
    /weather returned to normal/i
  ];

  function processLog(el) {
    if (stateApi) return;
    if (!el || el.nodeType !== 1) return;

    const text = (el.innerText || el.textContent || "").trim();
    if (!text || processedLogText.get(el) === text) return;
    processedLogText.set(el, text);

    if (/\b(?:won|lost) the battle\b|\bbattle ended in a tie\b|\bthe battle was a tie\b/i.test(text)) {
      setTerrain("none");
      setWeather("none");
      setTrickRoom(false);
      return;
    }

    for (const [pattern, name] of terrainStart) {
      if (pattern.test(text)) setTerrain(name);
    }

    if (/twisted the dimensions|dimensions twisted|trick room|twisted dimensions/i.test(text)) setTrickRoom(true);
    if (/twisted dimensions returned to normal|dimensions returned to normal/i.test(text)) setTrickRoom(false);

    for (const [pattern, name] of weatherStart) {
      if (pattern.test(text)) setWeather(name);
    }

    if (terrainEnd.some(pattern => pattern.test(text))) setTerrain("none");
    if (weatherEnd.some(pattern => pattern.test(text))) setWeather("none");
  }

  const LOG_MESSAGE_SELECTOR = ".battle-log .message, .battle-history .message, .battle-log > .battle-history";

  function scan(root = document) {
    if (!root || stateApi) return;

    if (root.nodeType === 1 && root.matches?.(LOG_MESSAGE_SELECTOR)) {
      processLog(root);
    }

    root.querySelectorAll?.(LOG_MESSAGE_SELECTOR).forEach(processLog);

    if (root.nodeType === 1 && root.matches?.(".battle-history") &&
        !root.querySelector(".message, .battle-history") &&
        root.children.length <= 1) {
      processLog(root);
    }
  }

  function containsBattleScene(node) {
    return node?.nodeType === 1 &&
      (node.matches?.(".innerbattle") || !!node.querySelector?.(".innerbattle"));
  }

  const observer = new MutationObserver(records => {
    checkBattleTransition();
    let sceneAdded = false;

    for (const record of records) {
      for (const node of record.addedNodes || []) {
        if (node.nodeType !== 1) continue;
        if (containsBattleScene(node)) sceneAdded = true;
      }

      if (stateApi) continue; // log parsing is only needed as a fallback

      const target = record.target?.nodeType === 1 ? record.target : record.target?.parentElement;
      const inLog = !!target?.closest?.(".battle-log, .battle-history");

      if (record.type === "characterData" && inLog) {
        const message = target?.closest?.(LOG_MESSAGE_SELECTOR);
        if (message) processLog(message);
        else {
          const history = target?.closest?.(".battle-history");
          if (history) scan(history);
        }
      }

      for (const node of record.addedNodes || []) {
        if (node.nodeType !== 1) continue;
        if (
          node.matches?.(LOG_MESSAGE_SELECTOR) ||
          node.matches?.(".battle-log, .battle-history") ||
          node.querySelector?.(LOG_MESSAGE_SELECTOR)
        ) {
          scan(node);
        }
      }

      if (inLog && target) {
        const message = target.matches?.(LOG_MESSAGE_SELECTOR)
          ? target
          : target.closest?.(LOG_MESSAGE_SELECTOR);
        if (message) processLog(message);
      }
    }

    if (sceneAdded) setupAllScenes();
  });

  observer.observe(document.body, {
    childList: true,
    subtree: true,
    characterData: true
  });

  setupAllScenes();
  pollBattleState();

  window.PSFXAuto = {
    // manual test helpers: auto-sync pauses for 10s so you can see the effect
    terrain(name) { manualUntil = performance.now() + 10000; setTerrain(name); },
    weather(name) { manualUntil = performance.now() + 10000; setWeather(name); },
    testTerrain(name = "grassy") { this.terrain(name); },
    testWeather(name = "rain") { this.weather(name); },
    trickRoom(active = true) { manualUntil = performance.now() + 10000; setTrickRoom(active); },
    clear() { manualUntil = 0; setTerrain("none"); setWeather("none"); setTrickRoom(false); },
    stop() {
      stopped = true;
      observer.disconnect();
      cancelAnimationFrame(animationFrame);
      if (stateTimer) clearTimeout(stateTimer);
      scenes.forEach(scene => {
        scene.querySelector(".psfx-auto-bg")?.remove();
        scene.querySelector(".psfx-auto-canvas")?.remove();
        delete scene._psfx;
        scene.classList.remove("psfx-custom-field-active");
        scene.querySelector(".psfx-status-overlay")?.remove();
      });
      scenes.clear();
      style.remove();
    },
    getState() {
      const b = currentBattle();
      const vis = [...document.querySelectorAll(".innerbattle")].filter(s => s.offsetParent !== null);
      return {
        ...state,
        visibleScenes: vis.length,
        visibleSceneHasLayers: vis.some(s => layersAlive(s)),
        battleFound: !!b,
        dom: stateFromDom(),
        stateApi,
        scenes: scenes.size,
        battleWeather: b?.weather,
        battlePseudoWeather: b?.pseudoWeather,
        statusLines: statusLines(b),
        battleKeys: b ? Object.keys(b).filter(k => /weather|terrain|field|pseudo/i.test(k)) : []
      };
    }
  };

  window.PSFXAutoTrigger = {
    stop() { observer.disconnect(); },
    scan
  };

  animationFrame = requestAnimationFrame(render);

  console.log("[PSFX] Terrain + weather effects ready!");
})();


// ======================= PART 2: CAMERA =======================
(() => {
  try { window.PSFXCam?.stop?.(); } catch {}
  try { window.__cam?.stop?.(); } catch {}
  document.getElementById("psfx-cam-style")?.remove();

  const settings = {
    shotTime: 7,
    frontTime: 11,
    perspective: 900,
    intensity: 0.85,
    ease: 0.05,
    quiet: 1.6,
    sideButton: null,
    off: ["Front view"]   // front view (team switch) disabled: it caused glitches. PSFXCam.set({ off: [] }) re-enables it
  };

  const sm = x => x * x * (3 - 2 * x);
  const cl = x => Math.max(0, Math.min(1, x));
  const seg = (p, a, b) => cl((p - a) / (b - a));

  const style = document.createElement("style");
  style.id = "psfx-cam-style";
  style.textContent = `.battle { overflow: hidden !important; }`;
  document.head.appendChild(style);

  let lastLog = performance.now();
  let lockedTurn = null;
  let ignoreUntil = 0;

  const logObserver = new MutationObserver(records => {
    if (records.some(r => r.target.closest?.(".battle-log"))) lastLog = performance.now();
  });
  logObserver.observe(document.body, { childList: true, subtree: true });

  const onClick = e => {
    const btn = e.target.closest?.("button[name]");
    if (!btn) return;
    const name = btn.getAttribute("name");
    if (/^choose|^shift|^mega|^zmove|^ultra|^dynamax|^terastallize/i.test(name)) {
      lockedTurn = (window.PS?.room || window.PS?.curRoom)?.battle?.turn ?? -1;
    } else if (/undo/i.test(name)) {
      lockedTurn = null;
    }
  };
  document.addEventListener("click", onClick, true);

  function menuVisible() {
    // old battle rooms stay in the page (hidden), so check ALL menus and accept any visible one
    return [...document.querySelectorAll(".movemenu, .switchmenu")].some(menu => {
      if (menu.getClientRects().length === 0) return false;
      const cs = getComputedStyle(menu);
      return cs.visibility !== "hidden" && cs.display !== "none";
    });
  }

  function guards() {
    const b = (window.PS?.room || window.PS?.curRoom)?.battle;
    const turn = b?.turn ?? -1;
    if (lockedTurn !== null && turn !== lockedTurn) lockedTurn = null;

    return {
      menu: menuVisible(),
      locked: lockedTurn !== null,
      animating: b ? b.atQueueEnd === false : false,
      quietFor: (performance.now() - lastLog) / 1000
    };
  }

  function isChoosing() {
    const g = guards();
    if (performance.now() < ignoreUntil) return !g.locked;
    return g.menu && !g.locked && !g.animating && g.quietFor > settings.quiet;
  }

  let swapped = false;

  function findSideButton() {
    const visible = el => el.offsetParent !== null || getComputedStyle(el).position === "fixed";
    if (settings.sideButton) {
      const all = [...document.querySelectorAll(settings.sideButton)];
      return all.find(visible) || all[0] || null;
    }

    const direct = [...document.querySelectorAll(
      'button[name="switchSides"], button[name="switchViewpoint"], [data-action="switchSides"], [data-action="switchViewpoint"]'
    )];
    if (direct.length) return direct.find(visible) || direct[0];

    const re = /view\s*point|(switch|swap|flip|change)\s*(the\s*)?(sides?|view|camera|angle)|perspective/i;
    const found = [...document.querySelectorAll('button, a.button, [role="button"]')].filter(el =>
      !el.closest(".movemenu, .switchmenu") &&
      re.test(`${el.textContent} ${el.title || ""} ${el.getAttribute("aria-label") || ""} ${el.getAttribute("name") || ""} ${el.id}`)
    );
    return found.find(visible) || found[0] || null;
  }

  function canSwap() {
    const b = (window.PS?.room || window.PS?.curRoom)?.battle;
    return !!findSideButton() || typeof b?.switchViewpoint === "function" || typeof b?.switchSides === "function";
  }

  function doSwap() {
    const b = (window.PS?.room || window.PS?.curRoom)?.battle;
    ignoreUntil = performance.now() + 2800;
    const btn = findSideButton();
    if (btn) { btn.click(); return true; }
    if (typeof b?.switchViewpoint === "function") { b.switchViewpoint(); return true; }
    if (typeof b?.switchSides === "function") { b.switchSides(); return true; }
    return false;
  }

  function swapSide() { if (doSwap()) swapped = !swapped; }
  function restoreSide() { if (swapped) { doSwap(); swapped = false; } }

  function ownNear() {
    const b = (window.PS?.room || window.PS?.curRoom)?.battle;
    return !b || !b.mySide || !b.nearSide || b.nearSide === b.mySide;
  }

  const opponentSide = b => b?.mySide?.foe ||
    b?.sides?.find(side => side && side !== b.mySide) ||
    (b?.nearSide === b?.mySide ? b?.farSide : b?.nearSide) || null;

  function spriteCenter(scene, which) {
    const b = (window.PS?.room || window.PS?.curRoom)?.battle;
    const side = which === "own" ? (b?.mySide || b?.nearSide) : (opponentSide(b) || b?.farSide);
    const sp = side?.active?.find(Boolean)?.sprite;
    const root = sp?.$el?.[0] || sp?.el;
    const el = root?.querySelector?.("img, canvas") || root;
    if (!el) return null;

    const r = el.getBoundingClientRect();
    const sr = scene.getBoundingClientRect();
    const k = sr.width / (scene.offsetWidth || sr.width || 1);
    const x = (r.left + r.width / 2 - sr.left) / k;
    const y = (r.top + r.height * 0.55 - sr.top) / k;
    return Number.isFinite(x) && Number.isFinite(y) ? { x, y } : null;
  }

  function measureFocus(scene, which) {
    return spriteCenter(scene, which);
  }

  function resolveFocus(scene, which) {
    const fallback = { x: scene.offsetWidth / 2, y: scene.offsetHeight * 0.62 };
    return (which !== "center" && measureFocus(scene, which)) || fallback;
  }

  function refocusLater() {
    setTimeout(() => {
      const scene = getScene();
      if (!scene || !shot) return;
      const f = measureFocus(scene, "own");
      if (f) focusT = f;
    }, 350);
  }

  const shots = [
    { name: "Top-down", focus: "center", pose: p => ({ rx: 40, ry: 0, rz: (p - .5) * 6, zoom: 1.2 }) },
    { name: "Own close-up", focus: "own", pose: p => ({ rx: 6, ry: (p - .5) * -14, rz: 0, zoom: 1.7 }) },
    { name: "Foe push-in", focus: "foe", pose: p => ({ rx: 0, ry: (p - .5) * 16, rz: 0, zoom: 1.5 + p * 0.25 }) },
    { name: "Orbit", focus: "center", pose: p => ({ rx: 10, ry: -32 + p * 64, rz: 0, zoom: 1.15 }) },
    { name: "Low angle", focus: "own", pose: p => ({ rx: -16, ry: (p - .5) * 12, rz: 0, zoom: 1.4 }) },
    {
      name: "Front view",
      focus: "own",
      front: true,
      absolute: true,
      time: () => settings.frontTime,
      events: [
        { at: 0.20, run: () => { swapSide(); refocusLater(); } },
        { at: 0.88, run: () => { swapSide(); refocusLater(); } }
      ],
      pose: p => {
        let rx, ry, zoom;
        if (p < 0.20) {
          const u = sm(seg(p, 0, 0.20)); ry = 55 * u; zoom = 1 + 0.25 * u; rx = 8 * u;
        } else if (p < 0.42) {
          const u = sm(seg(p, 0.20, 0.42)); ry = -55 * (1 - u); zoom = 1.25 + 0.55 * u; rx = 8 - 3 * u;
        } else if (p < 0.72) {
          const u = seg(p, 0.42, 0.72); ry = 8 * u; zoom = 1.8; rx = 5;
        } else if (p < 0.88) {
          const u = sm(seg(p, 0.72, 0.88)); ry = 8 + 47 * u; zoom = 1.8 - 0.55 * u; rx = 5 + 3 * u;
        } else {
          const u = sm(seg(p, 0.88, 1)); ry = -55 * (1 - u); zoom = 1.25 - 0.25 * u; rx = 8 * (1 - u);
        }
        return { rx, ry, rz: 0, zoom };
      }
    }
  ];

  let stopped = false;
  let raf = 0;
  let dirty = false;
  let warned = false;
  let amount = 0;
  let clock = 0;
  let last = performance.now();
  let prevChoosing = false;
  let lastCamBattle = (window.PS?.room || window.PS?.curRoom)?.battle || null;
  let shot = null;
  let shotIndex = -1;
  let cur = { fired: [] };
  let focus = { x: 320, y: 220 };
  let focusT = { x: 320, y: 220 };

  const shotLength = () => shot?.time?.() ?? settings.shotTime;

  function getScene() {
    return [...document.querySelectorAll(".innerbattle")].find(s => s.offsetParent !== null) || null;
  }

  function pickShot() {
    restoreSide();

    const frontOk = ownNear() && canSwap();
    if (!frontOk && !warned && !settings.off.includes("Front view")) {
      warned = true;
      console.log(
        "[PSFX] Front view skipped: no side-switch button found (or you're already on the other side). " +
        "Use PSFXCam.set({ sideButton: 'your css selector' }) to point at it."
      );
    }

    const pool = shots.map((s, i) => [s, i]).filter(([s]) =>
      !settings.off.includes(s.name) && !(s.front && !frontOk)
    );
    if (!pool.length) return;

    let choice;
    do { choice = pool[Math.floor(Math.random() * pool.length)]; }
    while (choice[1] === shotIndex && pool.length > 1);

    shotIndex = choice[1];
    shot = choice[0];
    clock = 0;
    cur = { fired: [] };

    const scene = getScene();
    if (scene) {
      const f = resolveFocus(scene, shot.focus);
      focus = { ...f };
      focusT = { ...f };
    }
    console.log("[PSFX] Shot:", shot.name);
  }

  function fireEvents() {
    if (!shot?.events) return;
    const p = clock / shotLength();
    shot.events.forEach((ev, i) => {
      if (!cur.fired[i] && p >= ev.at) {
        cur.fired[i] = true;
        ev.run();
      }
    });
  }

  // everything inside the scene except HUD pieces gets the camera transform
  // (that includes the backdrop, our effect layers, the Pokémon and their HP bars)
  function cameraTargets(scene) {
    return [...scene.children].filter(el => {
      const cls = String(el.className || "");
      return !/(^|\s)(leftbar|rightbar|messagebar|tooltips|turn|battle-options|psfx-status-overlay)(\s|$)/i.test(cls) &&
        !/(^|\s)(message|result)(\s|$)/i.test(cls);
    });
  }

  function applyCamera(scene) {
    if (!shot) return;

    focus.x += (focusT.x - focus.x) * 0.1;
    focus.y += (focusT.y - focus.y) * 0.1;

    const p = Math.min(1, clock / shotLength());
    const s = Math.sin(Math.PI * p);
    const env = shot.absolute ? 1 : s * s * (3 - 2 * s);
    const e = env * amount * settings.intensity;
    const pose = shot.pose(p);
    const zoom = 1 + (pose.zoom - 1) * e;

    const anglePanX = Math.sin((pose.ry || 0) * Math.PI / 180) * scene.offsetWidth * 0.16;
    const anglePanY = Math.sin((pose.rx || 0) * Math.PI / 180) * scene.offsetHeight * 0.12;
    const tx = ((scene.offsetWidth / 2 - focus.x) * 0.75 + anglePanX) * e;
    const ty = ((scene.offsetHeight / 2 - focus.y) * 0.75 + anglePanY) * e;
    const roll = (pose.rz || 0) * e;

    // safety: never write a broken transform (that can make everything vanish)
    if (![tx, ty, roll, zoom, focus.x, focus.y].every(Number.isFinite)) return;

    for (const el of cameraTargets(scene)) {
      const cls = String(el.className || "");
      // backdrop and the effect layers move together (slower parallax)
      const depth = /backdrop|psfx-auto/.test(cls) ? 0.6 : 1;
      const z = 1 + (zoom - 1) * depth;
      el.style.transformOrigin = `${focus.x - el.offsetLeft}px ${focus.y - el.offsetTop}px`;
      el.style.transform = `translate(${tx}px, ${ty}px) rotate(${roll}deg) scale(${z})`;
    }

    dirty = true;
  }

  function resetCamera() {
    document.querySelectorAll(".innerbattle").forEach(scene => {
      for (const el of cameraTargets(scene)) {
        el.style.transform = "";
        el.style.transformOrigin = "";
      }
    });
    dirty = false;
  }

  function render(now) {
    if (stopped) return;
    const dt = Math.min(0.1, (now - last) / 1000);
    last = now;

    // new battle (or switched room): wipe leftover camera state from the previous one
    const curBattle = (window.PS?.room || window.PS?.curRoom)?.battle || null;
    if (curBattle !== lastCamBattle) {
      lastCamBattle = curBattle;
      lockedTurn = null;
      swapped = false;
      prevChoosing = false;
      shot = null;
      clock = 0;
      amount = 0;
      ignoreUntil = 0;
      lastLog = performance.now();
      resetCamera();
    }

    const choosing = isChoosing();

    if (choosing && !prevChoosing) pickShot();
    if (!choosing && prevChoosing) restoreSide();
    prevChoosing = choosing;

    if (choosing) {
      clock += dt;
      if (clock >= shotLength()) pickShot();
      else fireEvents();
    }

    amount += ((choosing ? 1 : 0) - amount) * settings.ease;

    const scene = getScene();
    if (scene && amount > 0.003) {
      applyCamera(scene);
    } else if (dirty) {
      resetCamera();
    }

    raf = requestAnimationFrame(render);
  }

  function stop() {
    stopped = true;
    cancelAnimationFrame(raf);
    document.removeEventListener("click", onClick, true);
    logObserver.disconnect();
    resetCamera();
    style.remove();
  }

  raf = requestAnimationFrame(render);

  window.PSFXCam = {
    set(opts = {}) {
      Object.assign(settings, opts);
    },
    stop,
    getState() {
      return {
        choosing: isChoosing(),
        shot: shot?.name || null,
        settings: { ...settings }
      };
    }
  };

  window.__cam = window.PSFXCam;
})();

// ============================================================
//  PSFX Part 3: hover damage calculator + accurate turn counters
//  (v2: replaces Showdown's own move tooltip, shows BP + accuracy + enemy %)
//  Paste this AFTER Part 1 and Part 2 (or at the end of the same paste).
//  Settings:  PSFXCalc.set({ assume: "base" | "max" | "both", replaceNative: true })
//    base = opponent has 0 EVs, neutral nature (default)
//    max  = opponent has 252 EVs + beneficial nature in the defending stat
//    both = shows both lines
//    replaceNative = hide Showdown's own move tooltip while ours is showing
// ============================================================
(() => {
  try { window.PSFXCalc?.stop?.(); } catch {}
  document.getElementById("psfx-calc-style")?.remove();
  document.querySelectorAll(".psfx-turns, #psfx-calc-tip").forEach(el => el.remove());
  document.body.classList.remove("psfx-hide-native");

  const settings = { assume: "base", replaceNative: true };

  const toID = s => String(s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");
  const pokeRound = x => (x % 1 > 0.5 ? Math.ceil(x) : Math.floor(x));
  const mod = (v, m) => pokeRound(v * m);
  const boostMult = n => (n >= 0 ? (2 + n) / 2 : 2 / (2 - n));
  const D = () => (typeof Dex !== "undefined" ? Dex : window.Dex);
  const species = n => { const d = D(); return d.species?.get ? d.species.get(n) : d.getSpecies(n); };
  const moveData = n => { const d = D(); return d.moves?.get ? d.moves.get(n) : d.getMove(n); };

  // ---------------- type chart (self-contained so it can't break on client changes) ----------------
  const T = {
    normal:   { res: "rock steel", imm: "ghost" },
    fire:     { sup: "grass ice bug steel", res: "fire water rock dragon" },
    water:    { sup: "fire ground rock", res: "water grass dragon" },
    electric: { sup: "water flying", res: "electric grass dragon", imm: "ground" },
    grass:    { sup: "water ground rock", res: "fire grass poison flying bug dragon steel" },
    ice:      { sup: "grass ground flying dragon", res: "fire water ice steel" },
    fighting: { sup: "normal ice rock dark steel", res: "poison flying psychic bug fairy", imm: "ghost" },
    poison:   { sup: "grass fairy", res: "poison ground rock ghost", imm: "steel" },
    ground:   { sup: "fire electric poison rock steel", res: "grass bug", imm: "flying" },
    flying:   { sup: "grass fighting bug", res: "electric rock steel" },
    psychic:  { sup: "fighting poison", res: "psychic steel", imm: "dark" },
    bug:      { sup: "grass psychic dark", res: "fire fighting poison flying ghost steel fairy" },
    rock:     { sup: "fire ice flying bug", res: "fighting ground steel" },
    ghost:    { sup: "psychic ghost", res: "dark", imm: "normal" },
    dragon:   { sup: "dragon", res: "steel", imm: "fairy" },
    dark:     { sup: "psychic ghost", res: "fighting dark fairy" },
    steel:    { sup: "ice rock fairy", res: "fire water electric steel" },
    fairy:    { sup: "fighting dragon dark", res: "fire poison steel" },
  };
  function typeMult(atkType, defTypes) {
    const c = T[toID(atkType)];
    if (!c) return 1;
    let m = 1;
    for (const d of defTypes) {
      const id = toID(d);
      if (c.imm && c.imm.split(" ").includes(id)) return 0;
      if (c.sup && c.sup.split(" ").includes(id)) m *= 2;
      else if (c.res && c.res.split(" ").includes(id)) m *= 0.5;
    }
    return m;
  }

  const calcStat = (base, lvl, ev, nature, isHP) =>
    isHP
      ? Math.floor((2 * base + 31 + Math.floor(ev / 4)) * lvl / 100) + lvl + 10
      : Math.floor((Math.floor((2 * base + 31 + Math.floor(ev / 4)) * lvl / 100) + 5) * nature);

  // ---------------- finding the battle / room ----------------
  function visibleScene() {
    return [...document.querySelectorAll(".innerbattle")].find(s => s.offsetParent !== null) || null;
  }
  function currentRoom() {
    const ps = window.PS;
    const scene = visibleScene();
    if (ps?.rooms && scene) {
      for (const r of Object.values(ps.rooms)) {
        const el = r?.el || r?.$el?.[0];
        if (r?.battle && el?.contains?.(scene)) return r;
      }
    }
    return ps?.room || ps?.curRoom || null;
  }
  const opponentSide = b => b?.mySide?.foe ||
    b?.sides?.find(side => side && side !== b.mySide) ||
    (b?.nearSide === b?.mySide ? b?.farSide : b?.nearSide) || null;

  const normIdent = s => String(s || "").replace(/^(p\d)[a-z]?:\s*/i, "$1: ");
  function myServer(battle, room, mon, slot) {
    const list = battle.myPokemon || room?.request?.side?.pokemon || [];
    return (
      list.find(s => normIdent(s.ident) === normIdent(mon.ident)) ||
      list.find(s => String(s.details || "").split(",")[0] === mon.speciesForme) ||
      list[slot] || null
    );
  }

  function pickAttacker(battle, room, moveName) {
    const slots = (battle.mySide?.active || []).map((m, i) => ({ m, i })).filter(x => x.m && !x.m.fainted);
    if (!slots.length) return null;
    const mid = toID(moveName);
    const withMove = slots.filter(({ m, i }) => {
      const s = myServer(battle, room, m, i);
      return s?.moves?.some(x => {
        const a = toID(x);
        return a === mid || (a.startsWith("hiddenpower") && mid.startsWith("hiddenpower"));
      });
    });
    let chosen = withMove.length === 1 ? withMove[0] : null;
    if (!chosen) {
      const ch = room?.choice;
      const ci = typeof ch?.index === "function" ? ch.index() : (ch?.choices?.length ?? 0);
      chosen = slots.find(x => x.i === ci) || withMove[0] || slots[0];
    }
    return { mon: chosen.m, srv: myServer(battle, room, chosen.m, chosen.i), slot: chosen.i };
  }

  function typesOf(mon, sp) {
    try {
      const t = mon.getTypeList?.();
      if (Array.isArray(t) && t.length) return t;
    } catch {}
    if (mon.terastallized && mon.terastallized !== "Stellar") return [mon.terastallized];
    return sp?.types || ["Normal"];
  }

  // ---------------- the damage calculation ----------------
  const IMMUNE_ABILITY = {
    levitate: "ground", flashfire: "fire", waterabsorb: "water", stormdrain: "water", dryskin: "water",
    voltabsorb: "electric", lightningrod: "electric", motordrive: "electric", sapsipper: "grass",
    eartheater: "ground", wellbakedbody: "fire",
  };

  function compute(battle, atk, mv, foe, mode) {
    const { mon, srv } = atk;
    const aLvl = mon.level || 50;
    const dLvl = foe.level || 50;
    const fsp = species(foe.speciesForme || foe.name);
    const asp = species(mon.speciesForme || mon.name);
    if (!fsp?.baseStats || !asp?.baseStats) return null;
    if (mv.category === "Status") return { status: true };

    const id = toID(mv.name);
    const bs = fsp.baseStats;
    const ev = mode === "max" ? 252 : 0;
    const nat = mode === "max" ? 1.1 : 1;
    const maxHP = bs.hp === 1 ? 1 : calcStat(bs.hp, dLvl, ev, 1, true);
    const curPct = foe.maxhp ? (foe.hp / foe.maxhp) * 100 : 100;
    const curHP = Math.max(1, Math.round((curPct / 100) * maxHP));

    const wx = toID(battle.weather);
    const fieldIds = (battle.pseudoWeather || []).map(p => toID(Array.isArray(p) ? p[0] : (p?.id || p?.name)));
    const terrain = (fieldIds.find(x => x.endsWith("terrain")) || "").replace("terrain", "");

    const aAbility = toID(srv?.ability || srv?.baseAbility || mon.ability);
    const aItem = toID(srv?.item);
    const ignoreAb = ["moldbreaker", "teravolt", "turboblaze"].includes(aAbility);
    const fAbility = ignoreAb ? "" : toID(foe.ability);
    const fItem = toID(foe.item);

    const aTypes = asp.types || ["Normal"];
    const fTypes = typesOf(foe, fsp);
    const moveType = mv.type;
    let eff = typeMult(moveType, fTypes);
    if (IMMUNE_ABILITY[fAbility] === toID(moveType)) eff = 0;
    if (fAbility === "levitate" && toID(moveType) === "ground") eff = 0;

    const base = { name: foe.name || fsp.name, eff, maxHP, curPct, bp: mv.basePower };
    if (eff === 0) return { ...base, immune: true };

    // fixed-damage moves
    if (typeof mv.damage === "number" || mv.damage === "level") {
      const dmg = mv.damage === "level" ? aLvl : mv.damage;
      const pct = (dmg / maxHP) * 100;
      return { ...base, minPct: pct, maxPct: pct, remLo: Math.max(0, curPct - pct), remHi: Math.max(0, curPct - pct),
               koChance: dmg >= curHP ? 1 : 0 };
    }
    if (!mv.basePower) return { ...base, varies: true };

    const cat = mv.category;
    const defCat = /^(psyshock|psystrike|secretsword)$/.test(id) ? "Physical" : cat;

    // ---- attacking stat ----
    let A, aKey;
    if (id === "foulplay") {
      A = calcStat(bs.atk, dLvl, ev, nat, false);
      A = Math.floor(A * boostMult(foe.boosts?.atk || 0));
      aKey = "atk";
    } else {
      aKey = id === "bodypress" ? "def" : (cat === "Physical" ? "atk" : "spa");
      const raw = srv?.stats?.[aKey];
      if (!raw) return null;
      A = Math.floor(raw * boostMult(mon.boosts?.[aKey] || 0));
    }
    if (aKey === "atk" && (aAbility === "hugepower" || aAbility === "purepower") && id !== "foulplay") A = mod(A, 2);
    if (aKey === "atk" && aItem === "choiceband" && id !== "foulplay") A = mod(A, 1.5);
    if (aKey === "spa" && aItem === "choicespecs") A = mod(A, 1.5);
    if (aKey === "atk" && aAbility === "guts" && mon.status && id !== "foulplay") A = mod(A, 1.5);

    // ---- defending stat ----
    const dKey = defCat === "Physical" ? "def" : "spd";
    let Dv = calcStat(bs[dKey], dLvl, ev, nat, false);
    Dv = Math.floor(Dv * boostMult(foe.boosts?.[dKey] || 0));
    if (wx === "sandstorm" && dKey === "spd" && fTypes.includes("Rock")) Dv = mod(Dv, 1.5);
    if ((wx === "snow") && dKey === "def" && fTypes.includes("Ice")) Dv = mod(Dv, 1.5);
    if (fItem === "assaultvest" && dKey === "spd") Dv = mod(Dv, 1.5);
    Dv = Math.max(1, Dv);

    // ---- base power ----
    let bpm = 1;
    if (aAbility === "technician" && mv.basePower <= 60) bpm *= 1.5;
    const grounded = (types, ab, item) => !types.includes("Flying") && ab !== "levitate" && item !== "airballoon";
    const aGround = grounded(aTypes, aAbility, aItem);
    const fGround = grounded(fTypes, fAbility, fItem);
    const mt = toID(moveType);
    if (terrain === "electric" && mt === "electric" && aGround) bpm *= 1.3;
    if (terrain === "grassy" && mt === "grass" && aGround) bpm *= 1.3;
    if (terrain === "psychic" && mt === "psychic" && aGround) bpm *= 1.3;
    if (terrain === "misty" && mt === "dragon" && fGround) bpm *= 0.5;
    const bp = mod(mv.basePower, bpm);

    let dmgBase = Math.floor(Math.floor(Math.floor(2 * aLvl / 5 + 2) * bp * A / Dv) / 50) + 2;

    // ---- spread ----
    const foes = (opponentSide(battle)?.active || []).filter(p => p && !p.fainted && p.hp > 0);
    const allies = (battle.mySide?.active || []).filter(p => p && !p.fainted && p !== mon);
    const spread =
      (mv.target === "allAdjacentFoes" && foes.length > 1) ||
      (mv.target === "allAdjacent" && foes.length + allies.length > 1);
    if (spread) dmgBase = mod(dmgBase, 0.75);

    // ---- weather ----
    if (wx === "raindance" || wx === "primordialsea") {
      if (mt === "water") dmgBase = mod(dmgBase, 1.5);
      if (mt === "fire") dmgBase = mod(dmgBase, wx === "primordialsea" ? 0 : 0.5);
    }
    if (wx === "sunnyday" || wx === "desolateland") {
      if (mt === "fire") dmgBase = mod(dmgBase, 1.5);
      if (mt === "water") dmgBase = mod(dmgBase, wx === "desolateland" ? 0 : 0.5);
    }

    // ---- STAB ----
    let stab = 1;
    const tera = mon.terastallized && mon.terastallized !== "Stellar" ? mon.terastallized : null;
    const hasOrig = aTypes.some(t => toID(t) === mt);
    if (tera) {
      if (toID(tera) === mt) stab = hasOrig ? 2 : 1.5;
      else if (hasOrig) stab = 1.5;
    } else if (hasOrig) stab = 1.5;
    if (aAbility === "adaptability" && stab >= 1.5) stab = stab === 2 ? 2.25 : 2;

    // ---- final modifiers ----
    const burn = mon.status === "brn" && cat === "Physical" && aAbility !== "guts" && id !== "facade";
    let fin = 1;
    if (aItem === "lifeorb") fin *= 1.3;
    if (aItem === "expertbelt" && eff > 1) fin *= 1.2;
    if (aAbility === "tintedlens" && eff < 1) fin *= 2;
    const fsc = opponentSide(battle)?.sideConditions || {};
    const has = k => !!fsc[k];
    if ((cat === "Physical" && (has("reflect") || has("auroraveil"))) ||
        (cat === "Special" && (has("lightscreen") || has("auroraveil")))) {
      fin *= foes.length > 1 ? 2732 / 4096 : 0.5;
    }
    if ((fAbility === "multiscale" || fAbility === "shadowshield") && foe.hp === foe.maxhp) fin *= 0.5;
    if (["filter", "solidrock", "prismarmor"].includes(fAbility) && eff > 1) fin *= 0.75;
    if (fAbility === "thickfat" && (mt === "fire" || mt === "ice")) fin *= 0.5;
    if (fAbility === "heatproof" && mt === "fire") fin *= 0.5;

    const hits = typeof mv.multihit === "number" ? mv.multihit : 1;
    const rolls = [];
    for (let r = 85; r <= 100; r++) {
      let d = Math.floor(dmgBase * r / 100);
      d = mod(d, stab);
      d = Math.floor(d * eff);
      if (burn) d = mod(d, 0.5);
      d = mod(d, fin);
      rolls.push(Math.max(1, d) * hits);
    }
    const minD = rolls[0], maxD = rolls[15];
    const minPct = (minD / maxHP) * 100, maxPct = (maxD / maxHP) * 100;
    return {
      ...base, bp, minPct, maxPct,
      remLo: Math.max(0, curPct - maxPct),
      remHi: Math.max(0, curPct - minPct),
      koChance: rolls.filter(d => d >= curHP).length / rolls.length,
      perHit: Array.isArray(mv.multihit), spread, stab,
    };
  }

  // ---------------- tooltip UI ----------------
  const style = document.createElement("style");
  style.id = "psfx-calc-style";
  style.textContent = `
    /* while our tooltip is up, Showdown's own move tooltip is hidden (ours shows everything it does + damage) */
    body.psfx-hide-native #tooltipwrapper,
    body.psfx-hide-native .tooltipinner,
    body.psfx-hide-native .tooltip { visibility: hidden !important; opacity: 0 !important; pointer-events: none !important; }

    /* guaranteed-KO target while hovering a move */
    .psfx-ko-glow {
      filter: drop-shadow(0 0 6px rgba(255,50,50,.85)) drop-shadow(0 0 2px rgba(255,80,80,.9)) !important;
    }

    #psfx-calc-tip {
      position: fixed; z-index: 2147483646; pointer-events: none; display: none;
      min-width: 230px; max-width: 310px; padding: 8px 10px; border-radius: 8px;
      background: rgba(12,15,27,.97); border: 1px solid rgba(160,185,255,.35);
      color: #fff; font: 12px/1.35 Arial, sans-serif; box-shadow: 0 4px 16px rgba(0,0,0,.5);
    }
    #psfx-calc-tip .h { font-weight: bold; margin-bottom: 3px; font-size: 13px; }
    #psfx-calc-tip .sub { opacity: .7; font-size: 10.5px; font-weight: normal; }
    #psfx-calc-tip .stats { display: flex; gap: 12px; margin: 3px 0 4px; font-size: 12px; }
    #psfx-calc-tip .stats b { color: #ffd76a; }
    #psfx-calc-tip .stats .pri { color: #8fe0a0; }
    #psfx-calc-tip .desc { opacity: .82; font-size: 11px; margin-top: 2px; }
    #psfx-calc-tip .foe { margin-top: 6px; padding-top: 5px; border-top: 1px solid rgba(255,255,255,.12); }
    #psfx-calc-tip .nm { font-weight: bold; }
    #psfx-calc-tip .se { color: #ff9b6b; } #psfx-calc-tip .nve { color: #8fb8ff; } #psfx-calc-tip .imm { color: #aaa; }
    #psfx-calc-tip .ko { color: #ff5e5e; font-weight: bold; } #psfx-calc-tip .pko { color: #ffb347; }
    #psfx-calc-tip .bar { display: flex; height: 8px; background: #2a2f44; border-radius: 4px; overflow: hidden; margin: 3px 0; }
    #psfx-calc-tip .bar .g { background: #4cc85a; } #psfx-calc-tip .bar .o { background: #ffae3a; } #psfx-calc-tip .bar .r { background: #e0443e; }

    .innerbattle .psfx-status-overlay:not(.psfx-turns) { visibility: hidden !important; }
    .psfx-turns {
      position: absolute !important; left: 7px; top: 7px; z-index: 2147483000; pointer-events: none;
      display: flex; flex-direction: column; gap: 2px; max-width: 220px; padding: 5px 7px;
      border: 1px solid rgba(220,230,255,.28); border-radius: 6px; background: rgba(12,15,27,.74);
      color: #fff; font: 11px/1.25 Arial, sans-serif; text-shadow: 0 1px 2px #000; white-space: nowrap;
    }
    .psfx-turns .sep { opacity: .55; font-size: 9.5px; margin-top: 2px; }
  `;
  document.head.appendChild(style);

  const tip = document.createElement("div");
  tip.id = "psfx-calc-tip";
  document.body.appendChild(tip);

  const el = (tag, cls, text) => {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  };
  const fmt = n => (Math.round(n * 10) / 10).toFixed(1).replace(/\.0$/, "");

  const TARGETS = {
    normal: "1 target", any: "1 target", adjacentFoe: "1 foe", adjacentAlly: "1 ally",
    adjacentAllyOrSelf: "ally or self", allAdjacentFoes: "Both foes", allAdjacent: "All adjacent",
    self: "Self", all: "Whole field", allySide: "Your side", foeSide: "Foe side",
    allies: "Allies", randomNormal: "Random foe", scripted: "Attacker",
  };

  // ---- short move descriptions, built from the move's own data ("Heals user 50% of damage dealt", "Hits 2-5 times"...) ----
  const STAT_NAMES = { atk: "Atk", def: "Def", spa: "SpA", spd: "SpD", spe: "Spe", accuracy: "Acc", evasion: "Eva" };
  const STATUS_VERB = { brn: "burn", par: "paralyze", psn: "poison", tox: "badly poison", slp: "sleep", frz: "freeze" };
  const STATUS_NAME = { brn: "Burns", par: "Paralyzes", psn: "Poisons", tox: "Badly poisons", slp: "Puts to sleep", frz: "Freezes" };
  const VOLATILE_VERB = { flinch: "flinch", confusion: "confuse" };
  const WEATHER_SET = { raindance: "Rain", sunnyday: "Sun", sandstorm: "Sandstorm", snow: "Snow", hail: "Hail" };
  const TERRAIN_SET = { electricterrain: "Electric Terrain", grassyterrain: "Grassy Terrain", mistyterrain: "Misty Terrain", psychicterrain: "Psychic Terrain" };
  const SIDE_SET = {
    tailwind: "Tailwind", reflect: "Reflect", lightscreen: "Light Screen", auroraveil: "Aurora Veil", safeguard: "Safeguard",
    stealthrock: "Stealth Rock", spikes: "Spikes", toxicspikes: "Toxic Spikes", stickyweb: "Sticky Web", mist: "Mist", luckychant: "Lucky Chant",
  };
  const VOLATILE_SET = {
    confusion: "Confuses target", leechseed: "Seeds target (drains HP each turn)", taunt: "Taunts target", substitute: "Makes a substitute (costs 25% HP)",
    encore: "Forces target to repeat its last move", yawn: "Target falls asleep next turn", curse: "Curses target", attract: "Infatuates target",
    foresight: "Lets Normal/Fighting hit Ghosts", protect: "Protects user this turn", endure: "Survives hits with 1 HP",
    focusenergy: "Raises crit rate", aquaring: "Heals user 1/16 HP each turn", ingrain: "Heals user 1/16 HP each turn, traps user",
    torment: "Target can't use the same move twice", disable: "Disables target's last move", followme: "Redirects foes' attacks to user",
    ragepowder: "Redirects foes' attacks to user", helpinghand: "Boosts ally's move by 50%", magiccoat: "Reflects status moves",
  };
  const boostText = b => Object.entries(b || {}).filter(([, v]) => v).map(([k, v]) => `${v > 0 ? "+" : ""}${v} ${STAT_NAMES[k] || k}`).join(", ");
  const fracPct = a => (Array.isArray(a) && a[1] ? Math.round((a[0] / a[1]) * 100) : null);

  function describeMove(mv) {
    const out = [];
    const id = toID(mv.id || mv.name);
    const selfTarget = mv.target === "self" || mv.target === "adjacentAllyOrSelf" || mv.target === "allySide" || mv.target === "allies";

    // multi-hit / fixed damage / special damage rules
    if (Array.isArray(mv.multihit)) out.push(`Hits ${mv.multihit[0]}-${mv.multihit[1]} times`);
    else if (typeof mv.multihit === "number" && mv.multihit > 1) out.push(`Hits ${mv.multihit} times`);
    if (mv.ohko) out.push("One-hit KO");
    if (mv.damage === "level") out.push("Damage = user's level");
    else if (typeof mv.damage === "number") out.push(`Always ${mv.damage} damage`);
    if (mv.willCrit) out.push("Always a critical hit");
    else if (mv.critRatio > 1) out.push("High critical-hit ratio");

    // drain / recoil / heal
    const drain = fracPct(mv.drain);
    if (drain) out.push(`Heals user ${drain}% of damage dealt`);
    const recoil = fracPct(mv.recoil);
    if (recoil) out.push(`User takes ${recoil}% of damage dealt as recoil`);
    if (mv.mindBlownRecoil || id === "chloroblast") out.push("User loses 50% max HP");
    const heal = fracPct(mv.heal);
    if (heal) out.push(`Heals ${selfTarget || mv.target === "self" ? "user" : "target"} ${heal}% HP`);
    if (mv.selfdestruct) out.push("User faints");

    // moves that don't act like a plain hit
    if (mv.flags?.charge) out.push("Charges first, hits next turn");
    if (mv.flags?.recharge) out.push("User must recharge next turn");
    if (mv.breaksProtect) out.push("Breaks through protection");
    if (mv.selfSwitch) out.push("User switches out after hitting");
    if (mv.forceSwitch) out.push("Forces the target to switch out");

    // field effects
    if (mv.weather) out.push(`Sets ${WEATHER_SET[toID(mv.weather)] || mv.weather} for 5 turns`);
    if (mv.terrain) out.push(`Sets ${TERRAIN_SET[toID(mv.terrain)] || mv.terrain} for 5 turns`);
    if (mv.pseudoWeather) {
      const pw = toID(mv.pseudoWeather);
      if (pw === "trickroom") out.push("Slower Pokémon move first for 5 turns");
      else if (pw === "gravity") out.push("Grounds everything for 5 turns");
      else if (TERRAIN_SET[pw]) out.push(`Sets ${TERRAIN_SET[pw]}`);
    }
    if (mv.sideCondition) {
      const sc = toID(mv.sideCondition);
      out.push(`Sets ${SIDE_SET[sc] || mv.sideCondition}`);
    }

    // status / stat changes
    if (mv.status && !mv.secondary) out.push(`${STATUS_NAME[mv.status] || "Inflicts " + mv.status} the target`);
    if (mv.volatileStatus && VOLATILE_SET[toID(mv.volatileStatus)] && mv.category === "Status") out.push(VOLATILE_SET[toID(mv.volatileStatus)]);
    if (mv.boosts && Object.keys(mv.boosts).length) {
      out.push(`${selfTarget ? "User" : "Target"}: ${boostText(mv.boosts)}`);
    }
    if (mv.self?.boosts && Object.keys(mv.self.boosts).length) out.push(`User: ${boostText(mv.self.boosts)} after hitting`);

    // secondary effects (chances)
    const secs = mv.secondaries || (mv.secondary ? [mv.secondary] : []);
    for (const s of secs) {
      if (!s) continue;
      const c = s.chance ? `${s.chance}% ` : "";
      if (s.status) out.push(`${c}chance to ${STATUS_VERB[s.status] || s.status}`.replace(/^(\d+% )chance/, "$1chance"));
      else if (s.volatileStatus && VOLATILE_VERB[toID(s.volatileStatus)]) out.push(`${c}chance to ${VOLATILE_VERB[toID(s.volatileStatus)]}`);
      else if (s.boosts && Object.keys(s.boosts).length) out.push(`${c}chance: target ${boostText(s.boosts)}`);
      else if (s.self?.boosts && Object.keys(s.self.boosts).length) out.push(`${c}chance: user ${boostText(s.self.boosts)}`);
    }

    // a few well-known one-offs that the data fields can't express
    const special = {
      knockoff: "Removes target's item (+50% power if it has one)", uturn: "User switches out after hitting", voltswitch: "User switches out after hitting",
      flipturn: "User switches out after hitting", partingshot: "Lowers target's Atk and SpA, then user switches out",
      fakeout: "First turn only; target flinches", firstimpression: "First turn only; target flinches",
      protect: "Protects user this turn", detect: "Protects user this turn", wideguard: "Protects team from spread moves",
      sleeptalk: "Uses a random move while asleep", rest: "Heals user fully and sleeps 2 turns", haze: "Resets all stat changes",
      substitute: "Makes a substitute (costs 25% HP)", bellydrum: "Max Atk, costs 50% HP",
      trick: "Swaps items with target", switcheroo: "Swaps items with target", wish: "Heals 50% HP next turn", spore: "Puts target to sleep",
      foulplay: "Uses the target's Attack stat", bodypress: "Uses the user's Defense as Attack", psyshock: "Special move that hits Defense",
      psystrike: "Special move that hits Defense", secretsword: "Special move that hits Defense", terablast: "Becomes Tera type when Terastallized",
    };
    if (special[id]) out.unshift(special[id]);

    // trim: keep the first few, remove duplicates
    return [...new Set(out)].slice(0, 3).join(" · ");
  }

  function resultBlock(r, label) {
    const box = el("div");
    if (r.immune) { box.appendChild(el("div", "imm", `${label}No effect`)); return box; }
    if (r.varies) { box.appendChild(el("div", "sub", `${label}Variable power: not calculated`)); return box; }
    const line = el("div", null, `${label}${fmt(r.minPct)}–${fmt(r.maxPct)}%${r.perHit ? " per hit" : ""}  →  ${fmt(r.remLo)}–${fmt(r.remHi)}% left`);
    box.appendChild(line);
    const bar = el("div", "bar");
    const seg = (cls, w) => { const s = el("div", cls); s.style.width = Math.max(0, w) + "%"; bar.appendChild(s); };
    seg("g", r.remLo); seg("o", r.remHi - r.remLo); seg("r", r.curPct - r.remHi);
    box.appendChild(bar);
    if (!r.perHit) {
      if (r.koChance >= 1) box.appendChild(el("div", "ko", "Guaranteed KO"));
      else if (r.koChance > 0) box.appendChild(el("div", "pko", `KO chance ${Math.round(r.koChance * 100)}%`));
    }
    return box;
  }

  const glowed = new Set();
  function clearGlow() {
    glowed.forEach(e => e.classList.remove("psfx-ko-glow"));
    glowed.clear();
  }
  function glowFoe(foe) {
    const sp = foe?.sprite;
    const root = sp?.$el?.[0] || sp?.el;
    const target = root?.querySelector?.("img, canvas") || root;
    if (!target) return;
    target.classList.add("psfx-ko-glow");
    glowed.add(target);
  }

  function hide() {
    tip.style.display = "none";
    document.body.classList.remove("psfx-hide-native");
    clearGlow();
  }

  function placeTip(btn) {
    tip.style.visibility = "hidden";
    tip.style.display = "block";
    const r = btn.getBoundingClientRect();
    const tw = tip.offsetWidth, th = tip.offsetHeight;
    let top = r.top - th - 8;
    if (top < 4) top = Math.min(window.innerHeight - th - 4, r.bottom + 8);
    const left = Math.max(4, Math.min(window.innerWidth - tw - 4, r.left + r.width / 2 - tw / 2));
    tip.style.top = top + "px";
    tip.style.left = left + "px";
    tip.style.visibility = "visible";
  }

  function show(btn) {
    const room = currentRoom();
    const battle = room?.battle;

    const tooltip = btn.getAttribute("data-tooltip") || "";
    let moveName = btn.getAttribute("data-move") ||
      (tooltip.startsWith("move|") ? tooltip.split("|")[1] : "") ||
      (btn.textContent || "").trim().split("\n")[0].trim();
    if (!moveName && room) {
      const idx = Number(btn.value) - 1;
      const ch = room?.choice;
      const ci = typeof ch?.index === "function" ? ch.index() : (ch?.choices?.length ?? 0);
      moveName = (room.request || battle?.request)?.active?.[ci]?.moves?.[idx]?.move;
    }
    if (!moveName) return hide();

    const mv = moveData(moveName);
    if (!mv || mv.exists === false) return hide();

    // we have enough to show a full tooltip, so Showdown's own one can go
    if (settings.replaceNative) document.body.classList.add("psfx-hide-native");

    tip.replaceChildren();
    clearGlow(); // moving straight from one move button to another doesn't fire hide()

    // ---- header: name, type, category ----
    const head = el("div", "h", mv.name);
    head.appendChild(el("span", "sub", `  ${mv.type} · ${mv.category}`));
    tip.appendChild(head);

    // ---- stats row: BP / Acc / priority ----
    const stats = el("div", "stats");
    const bpEl = el("span"); const accEl = el("span");
    const bpBase = mv.basePower ? String(mv.basePower) : "—";
    bpEl.append("BP ", Object.assign(el("b"), { textContent: bpBase }));
    const accTxt = mv.accuracy === true ? "—" : `${mv.accuracy}%`;
    accEl.append("Acc ", Object.assign(el("b"), { textContent: accTxt }));
    stats.append(bpEl, accEl);
    if (mv.priority) stats.appendChild(el("span", "pri", `Priority ${mv.priority > 0 ? "+" : ""}${mv.priority}`));
    const tgt = TARGETS[mv.target];
    if (tgt) stats.appendChild(el("span", "sub", tgt));
    tip.appendChild(stats);

    // Showdown's own short text when the client has it, otherwise one built from the move's data
    const descText = mv.shortDesc || describeMove(mv);
    if (descText) tip.appendChild(el("div", "desc", descText));

    // ---- damage vs each foe ----
    const atk = battle?.mySide && opponentSide(battle) ? pickAttacker(battle, room, moveName) : null;
    const foes = battle ? (opponentSide(battle)?.active || []).filter(p => p && !p.fainted && p.hp > 0) : [];

    if (mv.category !== "Status" && atk && foes.length) {
      const modes = settings.assume === "both" ? ["base", "max"] : [settings.assume];
      let shownBp = null;
      for (const foe of foes) {
        const first = compute(battle, atk, mv, foe, modes[0]);
        if (!first) continue;
        if (shownBp == null && first.bp != null && !first.status) shownBp = first.bp;
        if (!first.immune && !first.varies && !first.perHit && first.koChance >= 1) glowFoe(foe);
        const box = el("div", "foe");
        const title = el("div");
        title.appendChild(el("span", "nm", first.name));
        if (first.immune) title.appendChild(el("span", "imm", "  immune"));
        else if (first.eff > 1) title.appendChild(el("span", "se", `  ×${first.eff} super effective`));
        else if (first.eff < 1) title.appendChild(el("span", "nve", `  ×${first.eff} resisted`));
        box.appendChild(title);
        for (const m of modes) {
          const r = m === modes[0] ? first : compute(battle, atk, mv, foe, m);
          if (r) box.appendChild(resultBlock(r, modes.length > 1 ? (m === "base" ? "base bulk: " : "max bulk: ") : ""));
        }
        tip.appendChild(box);
      }
      // show the boosted BP (Technician, terrain...) next to the base one
      if (shownBp != null && mv.basePower && shownBp !== mv.basePower) {
        bpEl.append(Object.assign(el("span", "sub"), { textContent: ` (→${shownBp})` }));
      }
      tip.appendChild(el("div", "sub", settings.assume === "max" ? "Opp. assumed 252 EV + good nature" : "Opp. assumed 0 EV, neutral nature · 85–100% rolls"));
    }

    placeTip(btn);
  }

  const moveBtn = t => {
    const b = t?.closest?.('.movemenu button.movebutton, .movemenu button[data-cmd^="/move "]');
    return b && b.closest(".movemenu") ? b : null;
  };
  const onOver = e => {
    const b = moveBtn(e.target);
    if (!b) return;
    try { show(b); } catch (err) { console.warn("[PSFX] calc error:", err); hide(); }
  };
  const onOut = e => { if (moveBtn(e.target) && !moveBtn(e.relatedTarget)) hide(); };
  const onClick = () => hide();
  document.addEventListener("mouseover", onOver, true);
  document.addEventListener("mouseout", onOut, true);
  document.addEventListener("click", onClick, true);

  // ---------------- turn counters (weather / terrain / rooms / side conditions) ----------------
  const WEATHER_NAMES = {
    raindance: "Rain", primordialsea: "Heavy Rain", sunnyday: "Sun", desolateland: "Harsh Sun",
    sandstorm: "Sandstorm", snow: "Snow", hail: "Hail", deltastream: "Strong Winds",
  };
  const TIMED_SIDE = { tailwind: "Tailwind", reflect: "Reflect", lightscreen: "Light Screen", auroraveil: "Aurora Veil", safeguard: "Safeguard", mist: "Mist", luckychant: "Lucky Chant" };
  const LAYERED_SIDE = { stealthrock: "Stealth Rock", spikes: "Spikes", toxicspikes: "Toxic Spikes", stickyweb: "Sticky Web" };

  function buildLines(b) {
    if (!b) return [];
    const lines = [];
    const valueParts = value => {
      if (Array.isArray(value)) {
        const effect = value[0];
        const id = typeof effect === "string" ? effect : (effect?.name || effect?.id || "");
        return { id: toID(id), min: Number(value[1]), max: Number(value[2]), layers: Number(value[1]) };
      }
      if (value && typeof value === "object") {
        const effect = value.effect || value;
        const id = value.id || value.name || effect?.name || effect?.id || "";
        return {
          id: toID(id),
          min: Number(value.minTimeLeft ?? value.minDuration ?? value.duration),
          max: Number(value.timeLeft ?? value.maxTimeLeft ?? value.duration),
          layers: Number(value.layers ?? value.level ?? value.counter ?? 0)
        };
      }
      return { id: toID(value), min: NaN, max: NaN, layers: 0 };
    };
    const add = (label, min, max) => {
      const duration = Number.isFinite(min) && min > 0
        ? `: ${Math.ceil(min)} turn${Math.ceil(min) === 1 ? "" : "s"}${Number.isFinite(max) && max > min ? ` (up to ${Math.ceil(max)})` : ""}`
        : "";
      lines.push(label + duration);
    };

    const weather = toID(b.weather);
    if (weather && WEATHER_NAMES[weather]) add(WEATHER_NAMES[weather], b.weatherMinTimeLeft, b.weatherTimeLeft);

    const pseudo = b.pseudoWeather;
    const pseudoEntries = Array.isArray(pseudo)
      ? pseudo
      : (pseudo && typeof pseudo === "object"
        ? Object.entries(pseudo).map(([id, value]) => Array.isArray(value) ? [id, ...value] : { id, ...(value || {}) })
        : []);
    for (const entry of pseudoEntries) {
      const p = valueParts(entry);
      if (!p.id) continue;
      const label = ({
        electricterrain: "Electric Terrain", grassyterrain: "Grassy Terrain",
        mistyterrain: "Misty Terrain", psychicterrain: "Psychic Terrain",
        trickroom: "Trick Room", wonderroom: "Wonder Room", magicroom: "Magic Room",
        gravity: "Gravity", fairylock: "Fairy Lock"
      })[p.id];
      if (label) add(label, p.min, p.max);
    }

    const sideLines = (side, label) => {
      const out = [];
      for (const [id, value] of Object.entries(side?.sideConditions || {})) {
        const key = toID(id);
        const p = Array.isArray(value)
          ? { min: Number(value[2]), max: Number(value[3]), layers: Number(value[1]) }
          : valueParts(value);
        if (TIMED_SIDE[key]) out.push(TIMED_SIDE[key] +
          (Number.isFinite(p.min) && p.min > 0 ? `: ${Math.ceil(p.min)} turn${Math.ceil(p.min) === 1 ? "" : "s"}` : ""));
        else if (LAYERED_SIDE[key]) {
          const layers = Number.isFinite(p.layers) && p.layers > 0 ? p.layers :
            (Array.isArray(value) ? Number(value[1]) : Number(value?.layers ?? value?.level ?? 0));
          out.push(LAYERED_SIDE[key] + (layers > 1 ? ` ×${layers}` : ""));
        }
      }
      if (out.length) { lines.push({ sep: label }); lines.push(...out); }
    };
    sideLines(b.mySide, "Your side");
    sideLines(opponentSide(b), "Opponent side");
    return lines;
  }

  function updateTurns() {
    const scene = visibleScene();
    if (!scene) return;
    const host = scene.parentElement || scene;
    let box = host.querySelector(":scope > .psfx-turns");
    if (!box) {
      box = el("div", "psfx-turns");
      host.appendChild(box);
    }
    const battle = currentRoom()?.battle;
    const lines = battle ? buildLines(battle) : [];
    const key = JSON.stringify(lines);
    if (box._key === key) return;
    box._key = key;
    box.replaceChildren(...lines.map(l => (typeof l === "string" ? el("div", null, l) : el("div", "sep", l.sep))));
    box.style.display = lines.length ? "flex" : "none";
  }
  const turnTimer = setInterval(() => { try { updateTurns(); } catch (err) { console.warn("[PSFX] turns error:", err); } }, 200);

  window.PSFXCalc = {
    set(opts = {}) { Object.assign(settings, opts); if (!settings.replaceNative) document.body.classList.remove("psfx-hide-native"); },
    stop() {
      clearInterval(turnTimer);
      document.removeEventListener("mouseover", onOver, true);
      document.removeEventListener("mouseout", onOut, true);
      document.removeEventListener("click", onClick, true);
      document.body.classList.remove("psfx-hide-native");
      clearGlow();
      document.querySelectorAll(".psfx-turns, #psfx-calc-tip").forEach(e => e.remove());
      style.remove();
    },
  };
  console.log("[PSFX] Damage calc + turn counters ready. Hover a move!");
})();

// ============================================================
//  PSFX Part 4: speed-order badges + type-animated move buttons
//
//  1) A number under every Pokemon on stage = predicted move order next turn
//     (1 = first). "?" until the order has been seen / can be worked out.
//  2) Move buttons get a type-themed animation. A move with 3+ advantages
//     (stat boost, terrain, STAB, weather, super effective, accuracy)
//     glows gold and grows slightly.
//
//  Settings:  PSFXMoves.set({ anim: true, glow: true, accuracyMode: "perfect" | "all100" })
//             PSFXOrder.set({ show: true })
//  Debug:     PSFXOrder.debug()   PSFXMoves.explain()
// ============================================================
(() => {
  try { window.PSFXOrder?.stop?.(); } catch {}
  try { window.PSFXMoves?.stop?.(); } catch {}
  document.getElementById("psfx-p4-style")?.remove();
  document.querySelectorAll(".psfx-badge").forEach(e => e.remove());

  const settings = { show: true, anim: true, glow: true, accuracyMode: "perfect" };

  // ---------------- helpers ----------------
  const toID = s => String(s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");
  const boostMult = n => (n >= 0 ? (2 + n) / 2 : 2 / (2 - n));
  const D = () => (typeof Dex !== "undefined" ? Dex : window.Dex);
  const species = n => { const d = D(); return d.species?.get ? d.species.get(n) : d.getSpecies(n); };
  const moveData = n => { const d = D(); return d.moves?.get ? d.moves.get(n) : d.getMove(n); };
  const alive = p => !!p && !p.fainted && p.hp > 0;
  const normIdent = s => String(s || "").replace(/^(p\d)[a-z]?:\s*/i, "$1: ");

  const visibleScene = () => [...document.querySelectorAll(".innerbattle")].find(s => s.offsetParent !== null) || null;
  function currentRoom() {
    const ps = window.PS;
    const scene = visibleScene();
    if (ps?.rooms && scene) {
      for (const r of Object.values(ps.rooms)) {
        const el = r?.el || r?.$el?.[0];
        if (r?.battle && el?.contains?.(scene)) return r;
      }
    }
    return ps?.room || ps?.curRoom || null;
  }
  const opponentSide = b => b?.mySide?.foe ||
    b?.sides?.find(side => side && side !== b.mySide) ||
    (b?.nearSide === b?.mySide ? b?.farSide : b?.nearSide) || null;

  const T = {
    normal: { res: "rock steel", imm: "ghost" },
    fire: { sup: "grass ice bug steel", res: "fire water rock dragon" },
    water: { sup: "fire ground rock", res: "water grass dragon" },
    electric: { sup: "water flying", res: "electric grass dragon", imm: "ground" },
    grass: { sup: "water ground rock", res: "fire grass poison flying bug dragon steel" },
    ice: { sup: "grass ground flying dragon", res: "fire water ice steel" },
    fighting: { sup: "normal ice rock dark steel", res: "poison flying psychic bug fairy", imm: "ghost" },
    poison: { sup: "grass fairy", res: "poison ground rock ghost", imm: "steel" },
    ground: { sup: "fire electric poison rock steel", res: "grass bug", imm: "flying" },
    flying: { sup: "grass fighting bug", res: "electric rock steel" },
    psychic: { sup: "fighting poison", res: "psychic steel", imm: "dark" },
    bug: { sup: "grass psychic dark", res: "fire fighting poison flying ghost steel fairy" },
    rock: { sup: "fire ice flying bug", res: "fighting ground steel" },
    ghost: { sup: "psychic ghost", res: "dark", imm: "normal" },
    dragon: { sup: "dragon", res: "steel", imm: "fairy" },
    dark: { sup: "psychic ghost", res: "fighting dark fairy" },
    steel: { sup: "ice rock fairy", res: "fire water electric steel" },
    fairy: { sup: "fighting dragon dark", res: "fire poison steel" },
  };
  function typeMult(atkType, defTypes) {
    const c = T[toID(atkType)];
    if (!c) return 1;
    let m = 1;
    for (const d of defTypes) {
      const id = toID(d);
      if (c.imm && c.imm.split(" ").includes(id)) return 0;
      if (c.sup && c.sup.split(" ").includes(id)) m *= 2;
      else if (c.res && c.res.split(" ").includes(id)) m *= 0.5;
    }
    return m;
  }
  function typesOf(mon, sp) {
    try { const t = mon.getTypeList?.(); if (Array.isArray(t) && t.length) return t; } catch {}
    if (mon.terastallized && mon.terastallized !== "Stellar") return [mon.terastallized];
    return sp?.types || ["Normal"];
  }

  const fieldIds = b => (b.pseudoWeather || []).map(p => toID(Array.isArray(p) ? p[0] : (p?.id || p?.name)));
  const isTR = b => fieldIds(b).some(x => x.includes("trickroom"));
  const terrainOf = b => (fieldIds(b).find(x => x.endsWith("terrain")) || "").replace("terrain", "");

  const isOwn = (b, m) => !!b.myPokemon && m.side === b.mySide;
  function serverOf(b, m) {
    const list = b.myPokemon || [];
    const slot = (b.mySide?.active || []).indexOf(m);
    return list.find(s => normIdent(s.ident) === normIdent(m.ident)) || (slot >= 0 ? list[slot] : null) || null;
  }

  // ============================================================
  //  PART A: SPEED ORDER
  // ============================================================
  function spdMult(b, m, ability) {
    let v = boostMult(m.boosts?.spe || 0);
    if (m.side?.sideConditions?.tailwind) v *= 2;
    const w = toID(b.weather), terr = terrainOf(b);
    if (m.status === "par" && ability !== "quickfeet") v *= 0.5;
    if (ability === "quickfeet" && m.status) v *= 1.5;
    if (
      (ability === "swiftswim" && /^(raindance|primordialsea)$/.test(w)) ||
      (ability === "chlorophyll" && /^(sunnyday|desolateland)$/.test(w)) ||
      (ability === "sandrush" && w === "sandstorm") ||
      (ability === "slushrush" && /^(snow|hail)$/.test(w)) ||
      (ability === "surgesurfer" && terr === "electric")
    ) v *= 2;
    return v;
  }
  function ownEff(b, m) {
    const s = serverOf(b, m);
    const base = s?.stats?.spe;
    if (!base) return null;
    let v = base * spdMult(b, m, toID(s.ability || s.baseAbility || m.ability));
    const item = toID(s.item);
    if (item === "choicescarf") v *= 1.5;
    if (item === "ironball" || item === "machobrace") v *= 0.5;
    return v;
  }
  const oppMult = (b, m) => spdMult(b, m, toID(m.ability));

  const stateOf = b => (b.__psfxSpd ||= { bounds: new Map(), cons: new Map(), list: [], lastTurn: null, seq: 0, done: new Set(), snap: new Map(), tr: false, disrupt: false, hooked: false, events: 0 });
  const boundsOf = (st, id) => { let x = st.bounds.get(id); if (!x) st.bounds.set(id, x = { lo: 0, hi: Infinity }); return x; };

  function snapshot(b, st) {
    st.snap = new Map();
    for (const m of [...(b.mySide?.active || []), ...(opponentSide(b)?.active || [])]) {
      if (!alive(m)) continue;
      st.snap.set(normIdent(m.ident), { own: isOwn(b, m), eff: isOwn(b, m) ? ownEff(b, m) : null, mult: oppMult(b, m) });
    }
  }

  // f's effective speed >= s's effective speed
  function recordFaster(st, f, s) {
    const sf = st.snap.get(f), ss = st.snap.get(s);
    if (!sf || !ss) return;
    if (sf.own && ss.own) return;
    if (sf.own) {
      if (!sf.eff) return;
      const bd = boundsOf(st, s);
      const v = sf.eff / ss.mult;
      if (v < bd.lo) bd.lo = 0;
      bd.hi = v;
    } else if (ss.own) {
      if (!ss.eff) return;
      const bd = boundsOf(st, f);
      const v = ss.eff / sf.mult;
      if (v > bd.hi) bd.hi = Infinity;
      bd.lo = v;
    } else {
      st.cons.delete(`${s}|${f}`);
      st.cons.set(`${f}|${s}`, ss.mult / sf.mult);
    }
  }

  const PRIO_ABILITIES = ["prankster", "galewings", "myceliummight", "stall", "quickdraw"];
  function skipMove(mon, mv) {
    let abil;
    if (mon.ability) abil = [toID(mon.ability)];
    else { try { abil = Object.values(species(mon.speciesForme || mon.name)?.abilities || {}).map(toID); } catch { abil = []; } }
    if (mv.category === "Status" && (abil.includes("prankster") || abil.includes("myceliummight") || abil.includes("stall"))) return true;
    if (toID(mv.type) === "flying" && abil.includes("galewings")) return true;
    if (abil.includes("quickdraw")) return true;
    return false;
  }

  function onMove(b, mon, mvArg, kw) {
    const from = String(kw?.from || "");
    if (from && !/lockedmove/i.test(from)) return; // Dancer, Sleep Talk, Instruct etc. aren't speed-ordered
    if (!mon || !mon.side) return;
    const st = stateOf(b);
    st.events++;
    if (st.lastTurn !== b.turn) {
      st.lastTurn = b.turn; st.list = []; st.seq = 0; st.disrupt = false;
      st.tr = isTR(b);
      snapshot(b, st);
    }
    const key = b.turn + ":" + st.seq++;
    const fresh = !st.done.has(key);
    st.done.add(key);

    const mv = moveData(mvArg?.name || mvArg);
    if (!mv) return;
    const id = toID(mv.id || mv.name);
    let prio = mv.priority || 0;
    if (id === "grassyglide" && terrainOf(b) === "grassy") prio += 1;

    const cur = { id: normIdent(mon.ident), prio, skip: st.disrupt || skipMove(mon, mv) };
    if (fresh && !cur.skip) {
      for (const e of st.list) {
        if (e.skip || e.prio !== cur.prio || e.id === cur.id) continue;
        // e moved before cur  -> (normal) e is faster, (Trick Room) e is slower
        if (st.tr) recordFaster(st, cur.id, e.id); else recordFaster(st, e.id, cur.id);
      }
    }
    st.list.push(cur);
    if (id === "afteryou" || id === "quash" || id === "instruct") st.disrupt = true;
  }

  const hooked = new WeakSet();
  function hook(b) {
    if (!b || hooked.has(b)) return;
    hooked.add(b);
    if (typeof b.useMove === "function") {
      const orig = b.useMove;
      b.useMove = function (pokemon, move, target, kwArgs) {
        try { onMove(b, pokemon, move, kwArgs); } catch (e) { console.warn("[PSFX] speed hook:", e); }
        return orig.apply(this, arguments);
      };
    } else if (typeof b.runMajor === "function") {
      const orig = b.runMajor;
      b.runMajor = function (args, kwArgs, preempt) {
        try {
          if (args?.[0] === "move") onMove(b, b.getPokemon(args[1]), args[2], kwArgs);
        } catch (e) { console.warn("[PSFX] speed hook:", e); }
        return orig.apply(this, arguments);
      };
    } else {
      console.warn("[PSFX] Speed order: couldn't hook the battle (no useMove/runMajor found).");
    }
  }

  // ---- is a moving before b (next turn, ignoring priority)? true / false / null(unknown) ----
  function fasterNow(b, st, x, y) {
    const ox = isOwn(b, x), oy = isOwn(b, y);
    if (ox && oy) {
      const a = ownEff(b, x), c = ownEff(b, y);
      if (a == null || c == null || a === c) return null;
      return a > c;
    }
    const EPS = 1e-6;
    const oppVsOwn = (opp, sOwn) => {
      const bd = st.bounds.get(normIdent(opp.ident));
      if (!bd || sOwn == null) return null;
      const m = oppMult(b, opp);
      const faster = bd.lo * m >= sOwn - EPS && bd.lo > 0;
      const slower = bd.hi * m <= sOwn + EPS;
      if (faster && slower) return null;
      return faster ? true : slower ? false : null;
    };
    if (ox) { const r = oppVsOwn(y, ownEff(b, x)); return r == null ? null : !r; }
    if (oy) return oppVsOwn(x, ownEff(b, y));

    const ix = normIdent(x.ident), iy = normIdent(y.ident);
    const bx = st.bounds.get(ix), by = st.bounds.get(iy);
    const mx = oppMult(b, x), my = oppMult(b, y);
    if (bx && by) {
      if (bx.lo * mx > by.hi * my) return true;
      if (bx.hi * mx < by.lo * my) return false;
    }
    const k1 = st.cons.get(`${ix}|${iy}`); // x/y >= k1
    if (k1 != null && k1 >= my / mx - 1e-9) return true;
    const k2 = st.cons.get(`${iy}|${ix}`); // y/x >= k2
    if (k2 != null && k2 >= mx / my - 1e-9) return false;
    return null;
  }

  const labels = new Map(); // ident -> {text, own}
  function computeLabels() {
    labels.clear();
    const room = currentRoom();
    const b = room?.battle;
    if (!b?.mySide || !opponentSide(b)) return;
    hook(b);
    const st = stateOf(b);
    const mons = [...(b.mySide.active || []), ...(opponentSide(b)?.active || [])].filter(alive);
    const tr = isTR(b);
    for (const a of mons) {
      let before = 0, known = true;
      for (const c of mons) {
        if (c === a) continue;
        const f = fasterNow(b, st, a, c); // a faster than c
        if (f === null) { known = false; break; }
        const aFirst = tr ? !f : f;
        if (!aFirst) before++;
      }
      labels.set(normIdent(a.ident), { mon: a, text: known ? String(before + 1) : "?", own: a.side === b.mySide });
    }
  }

  const badges = new Map();
  let raf = 0, stopped = false;
  function renderBadges() {
    if (stopped) return;
    raf = requestAnimationFrame(renderBadges);
    const scene = visibleScene();
    const used = new Set();
    if (scene && settings.show) {
      const host = scene.parentElement || scene;
      if (getComputedStyle(host).position === "static") host.style.position = "relative";
      const hr = host.getBoundingClientRect();
      const k = hr.width / (host.offsetWidth || hr.width || 1);
      for (const [id, info] of labels) {
        const sp = info.mon.sprite;
        const root = sp?.$el?.[0] || sp?.el;
        const el = root?.querySelector?.("img, canvas") || root;
        if (!el) continue;
        const r = el.getBoundingClientRect();
        if (!r.width || !r.height) continue;
        let bd = badges.get(id);
        if (!bd || bd.parentElement !== host) {
          bd?.remove();
          bd = document.createElement("div");
          bd.className = "psfx-badge";
          host.appendChild(bd);
          badges.set(id, bd);
        }
        if (bd.textContent !== info.text) bd.textContent = info.text;
        bd.dataset.rank = info.text;
        bd.dataset.side = info.own ? "own" : "foe";
        bd.style.left = ((r.left + r.width / 2 - hr.left) / k) + "px";
        bd.style.top = ((r.bottom - hr.top) / k - 3) + "px";
        used.add(id);
      }
    }
    for (const [id, bd] of badges) if (!used.has(id)) { bd.remove(); badges.delete(id); }
  }
  const labelTimer = setInterval(() => { try { computeLabels(); } catch (e) { console.warn("[PSFX] order error:", e); } }, 150);

  // ============================================================
  //  PART B: MOVE BUTTON ANIMATIONS + GLOW
  // ============================================================
  const SVG_BOLT = "url(\"data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 30' preserveAspectRatio='none'%3E%3Cpolyline points='0,15 12,4 22,23 34,7 46,25 58,5 70,23 82,8 100,16' fill='none' stroke='%23fff36b' stroke-width='2.2' stroke-linejoin='bevel'/%3E%3C/svg%3E\")";
  const style = document.createElement("style");
  style.id = "psfx-p4-style";
  style.textContent = `
    /* ---------- speed badges ---------- */
    .psfx-badge {
      position: absolute; z-index: 2147483000; pointer-events: none; transform: translate(-50%, 0);
      min-width: 16px; height: 16px; padding: 0 3px; box-sizing: border-box; border-radius: 9px;
      font: bold 11px/14px Arial, sans-serif; text-align: center; color: #fff;
      background: rgba(12,15,27,.85); border: 1.5px solid #66aaff; text-shadow: 0 1px 2px #000;
    }
    .psfx-badge[data-side="foe"] { border-color: #ff7a6b; }
    .psfx-badge[data-rank="?"] { color: #b8bfd6; border-style: dashed; }
    .psfx-badge[data-rank="1"] { background: linear-gradient(#ffe27a, #e6a817); color: #2a1c00; text-shadow: none; }

    /* ---------- move buttons: base ---------- */
    .movemenu button.psfx-mb { position: relative; overflow: hidden; isolation: isolate; transition: scale .2s, box-shadow .25s, filter .25s; }
    .movemenu button.psfx-mb::before, .movemenu button.psfx-mb::after { content: ""; position: absolute; pointer-events: none; z-index: -1; }

    @keyframes psfx-rise   { to { background-position-y: -40px; } }
    @keyframes psfx-fall   { to { background-position-y: 40px; } }
    @keyframes psfx-slide  { to { background-position-x: 40px; } }
    @keyframes psfx-spin   { to { transform: rotate(360deg); } }
    @keyframes psfx-shine  { from { transform: translateX(-130%) skewX(-20deg); } to { transform: translateX(260%) skewX(-20deg); } }
    @keyframes psfx-twinkle{ 0%,100% { opacity: .15; } 50% { opacity: 1; } }
    @keyframes psfx-pulse  { 0%,100% { opacity: .35; } 50% { opacity: .9; } }
    @keyframes psfx-fire   { from { transform: scaleY(.75) translateY(2px); opacity: .8; } to { transform: scaleY(1.15) translateY(-2px); opacity: 1; } }
    @keyframes psfx-sway   { from { transform: skewX(-9deg); } to { transform: skewX(9deg); } }
    @keyframes psfx-zap    { 0%,86%,100% { opacity: 0; } 88% { opacity: .55; } 91% { opacity: 0; } 94% { opacity: .4; } }
    @keyframes psfx-bolt   { 0%,100% { opacity: .95; transform: translateX(0); } 25% { opacity: .35; transform: translateX(3px); } 50% { opacity: 1; transform: translateX(-3px); } 75% { opacity: .5; transform: translateX(2px); } }
    @keyframes psfx-punch  { 0%,80%,100% { translate: 0 0; } 84% { translate: -2px 1px; } 88% { translate: 2px -1px; } 92% { translate: -1px 0; } 96% { translate: 1px 1px; } }
    @keyframes psfx-burst  { 0%,70% { transform: scale(0); opacity: 0; } 78% { opacity: .8; } 100% { transform: scale(1.6); opacity: 0; } }
    @keyframes psfx-bob    { 0%,100% { translate: 0 0; } 50% { translate: 0 -2px; } }
    @keyframes psfx-crawl  { to { background-position: 30px 18px, -24px 30px; } }
    @keyframes psfx-rumble { 0%,100% { translate: 0 0; } 25% { translate: 0 1px; } 75% { translate: 0 -1px; } }

    /* Fire: flames + rising embers */
    .psfx-mb[data-psfx-type="Fire"]::before { left: 0; right: 0; bottom: -6px; height: 75%; transform-origin: bottom; animation: psfx-fire .7s ease-in-out infinite alternate;
      background: radial-gradient(ellipse 16px 26px at 10% 100%, #ffe066 0 25%, #ff8a1f 55%, transparent 74%),
                  radial-gradient(ellipse 18px 30px at 34% 106%, #ffd34d 0 25%, #ff6a1a 55%, transparent 74%),
                  radial-gradient(ellipse 16px 24px at 60% 100%, #ffe066 0 25%, #ff7a1a 55%, transparent 74%),
                  radial-gradient(ellipse 18px 30px at 86% 106%, #ffd34d 0 25%, #ff5a14 55%, transparent 74%); }
    .psfx-mb[data-psfx-type="Fire"]::after { inset: 0; background: radial-gradient(circle, #ffd27a 0 1.5px, transparent 2px) 20% 100% / 34px 40px, radial-gradient(circle, #ffb347 0 1.2px, transparent 2px) 70% 100% / 46px 40px; animation: psfx-rise 1.3s linear infinite; }
    /* Water: two sliding waves */
    .psfx-mb[data-psfx-type="Water"]::before { left: 0; right: 0; bottom: 0; height: 48%; background: radial-gradient(circle at 10px 0, transparent 9px, rgba(120,190,255,.55) 10px) 0 0 / 20px 100% repeat-x; animation: psfx-slide 2.2s linear infinite; }
    .psfx-mb[data-psfx-type="Water"]::after { left: 0; right: 0; bottom: 0; height: 32%; background: radial-gradient(circle at 10px 0, transparent 9px, rgba(190,230,255,.5) 10px) 6px 0 / 20px 100% repeat-x; animation: psfx-slide 1.5s linear infinite reverse; }
    /* Grass: swaying leaves + grass blades */
    .psfx-mb[data-psfx-type="Grass"]::before { inset: 0; background: repeating-linear-gradient(105deg, transparent 0 9px, rgba(90,225,110,.3) 9px 12px); transform-origin: bottom; animation: psfx-sway 1.8s ease-in-out infinite alternate; }
    .psfx-mb[data-psfx-type="Grass"]::after { left: -4px; right: -4px; bottom: 0; height: 32%; background: repeating-linear-gradient(90deg, rgba(40,175,65,.75) 0 2px, transparent 2px 6px); transform-origin: bottom; animation: psfx-sway 1.2s ease-in-out infinite alternate-reverse; }
    /* Electric: crackling bolt + flashes */
    .psfx-mb[data-psfx-type="Electric"]::before { inset: 0; background: ${SVG_BOLT} center / 100% 100% no-repeat; animation: psfx-bolt .45s steps(1) infinite; }
    .psfx-mb[data-psfx-type="Electric"]::after { inset: 0; background: rgba(255,240,120,.5); animation: psfx-zap 2.4s linear infinite; }
    /* Ice: chamfered crystal edges, shine, sparkles */
    .psfx-mb[data-psfx-type="Ice"] { clip-path: polygon(7px 0, calc(100% - 7px) 0, 100% 7px, 100% calc(100% - 7px), calc(100% - 7px) 100%, 7px 100%, 0 calc(100% - 7px), 0 7px); }
    .psfx-mb[data-psfx-type="Ice"]::before { top: 0; bottom: 0; left: 0; width: 45%; background: linear-gradient(115deg, transparent 30%, rgba(255,255,255,.6) 50%, transparent 70%); animation: psfx-shine 2.6s ease-in-out infinite; }
    .psfx-mb[data-psfx-type="Ice"]::after { inset: 0; background: radial-gradient(circle, #fff 0 1.2px, transparent 2px) 15% 30% / 38px 30px, radial-gradient(circle, #d8f3ff 0 1px, transparent 2px) 60% 70% / 44px 34px; animation: psfx-twinkle 1.6s ease-in-out infinite; }
    /* Fighting: punch shake + impact burst */
    .psfx-mb[data-psfx-type="Fighting"] { animation: psfx-punch 1.8s linear infinite; }
    .psfx-mb[data-psfx-type="Fighting"]::before { left: 50%; top: 50%; width: 70px; height: 70px; margin: -35px 0 0 -35px; background: radial-gradient(circle, rgba(255,120,60,.7) 0, rgba(255,60,40,.35) 35%, transparent 62%); animation: psfx-burst 1.8s linear infinite; }
    /* Poison: bubbles + purple haze */
    .psfx-mb[data-psfx-type="Poison"]::before { inset: 0; background: radial-gradient(circle, rgba(215,140,255,.75) 0 2.5px, rgba(160,60,220,.3) 3.5px, transparent 5px) 15% 100% / 30px 36px, radial-gradient(circle, rgba(215,140,255,.7) 0 1.8px, rgba(160,60,220,.3) 2.8px, transparent 4px) 65% 100% / 24px 30px; animation: psfx-rise 2s linear infinite; }
    .psfx-mb[data-psfx-type="Poison"]::after { left: 0; right: 0; bottom: 0; height: 55%; background: linear-gradient(transparent, rgba(150,50,210,.45)); animation: psfx-pulse 2s ease-in-out infinite; }
    /* Ground: dirt with jagged top, dust drifting */
    .psfx-mb[data-psfx-type="Ground"]::before { left: 0; right: 0; bottom: 0; height: 34%; background: linear-gradient(#b08850, #7a5a30); clip-path: polygon(0 40%, 8% 0, 16% 45%, 26% 5%, 37% 50%, 48% 0, 60% 45%, 72% 8%, 84% 48%, 93% 5%, 100% 40%, 100% 100%, 0 100%); animation: psfx-rumble .5s linear infinite; }
    .psfx-mb[data-psfx-type="Ground"]::after { inset: 0; background: radial-gradient(circle, rgba(210,175,120,.8) 0 1.2px, transparent 2px) 0 70% / 28px 26px, radial-gradient(circle, rgba(190,150,100,.7) 0 1px, transparent 2px) 0 40% / 36px 30px; animation: psfx-slide 1.4s linear infinite; }
    /* Flying: wind streaks */
    .psfx-mb[data-psfx-type="Flying"]::before { inset: 0; background: linear-gradient(90deg, transparent, rgba(255,255,255,.8), transparent) 0 22% / 50% 2px no-repeat, linear-gradient(90deg, transparent, rgba(235,245,255,.7), transparent) 0 62% / 40% 2px no-repeat, linear-gradient(90deg, transparent, rgba(255,255,255,.6), transparent) 0 85% / 55% 2px no-repeat; animation: psfx-slide .9s linear infinite; background-repeat: repeat-x; background-size: 60px 2px; }
    .psfx-mb[data-psfx-type="Flying"]::after { inset: 0; background: linear-gradient(90deg, transparent, rgba(255,255,255,.7), transparent) 0 42% / 50px 2px repeat-x, linear-gradient(90deg, transparent, rgba(220,235,255,.6), transparent) 0 75% / 70px 2px repeat-x; animation: psfx-slide 1.3s linear infinite; }
    /* Psychic: rotating magenta aura */
    .psfx-mb[data-psfx-type="Psychic"]::before { left: -50%; top: -150%; width: 200%; height: 400%; background: conic-gradient(transparent, rgba(255,90,220,.5), transparent 40%, rgba(150,90,255,.45), transparent 80%); animation: psfx-spin 4s linear infinite; }
    .psfx-mb[data-psfx-type="Psychic"]::after { inset: 0; background: radial-gradient(circle, rgba(255,150,240,.35), transparent 70%); animation: psfx-pulse 2s ease-in-out infinite; }
    /* Bug: crawling dots */
    .psfx-mb[data-psfx-type="Bug"]::before { inset: 0; background: radial-gradient(circle, rgba(150,220,60,.85) 0 1.8px, transparent 2.6px) 0 0 / 22px 18px, radial-gradient(circle, rgba(230,230,80,.7) 0 1.4px, transparent 2.4px) 8px 6px / 30px 24px; animation: psfx-crawl 1.6s steps(6) infinite; }
    /* Rock: rigid jagged edges + cracks + falling grit */
    .psfx-mb[data-psfx-type="Rock"] { clip-path: polygon(0 6px, 5% 0, 12% 5px, 20% 0, 31% 4px, 42% 0, 55% 5px, 66% 0, 78% 4px, 90% 0, 100% 5px, 100% calc(100% - 5px), 94% 100%, 82% calc(100% - 4px), 70% 100%, 58% calc(100% - 5px), 44% 100%, 30% calc(100% - 4px), 17% 100%, 7% calc(100% - 5px), 0 100%); }
    .psfx-mb[data-psfx-type="Rock"]::before { inset: 0; background: repeating-linear-gradient(135deg, rgba(0,0,0,.16) 0 6px, rgba(255,255,255,.08) 6px 12px); }
    .psfx-mb[data-psfx-type="Rock"]::after { inset: 0; background: radial-gradient(circle, rgba(220,205,170,.85) 0 1.2px, transparent 2px) 20% 0 / 30px 34px, radial-gradient(circle, rgba(180,165,130,.8) 0 1.6px, transparent 2.4px) 70% 0 / 42px 40px; animation: psfx-fall 1.2s linear infinite; }
    /* Ghost: floating + drifting mist */
    .psfx-mb[data-psfx-type="Ghost"] { animation: psfx-bob 2.4s ease-in-out infinite; }
    .psfx-mb[data-psfx-type="Ghost"]::before { inset: 0; background: radial-gradient(ellipse 40px 18px at 20% 60%, rgba(170,120,255,.5), transparent 70%), radial-gradient(ellipse 50px 20px at 70% 40%, rgba(120,90,200,.5), transparent 70%); background-size: 120px 100%; animation: psfx-slide 5s linear infinite; }
    .psfx-mb[data-psfx-type="Ghost"]::after { inset: 0; background: radial-gradient(circle at 30% 50%, rgba(255,255,255,.35) 0 2px, transparent 3px), radial-gradient(circle at 42% 50%, rgba(255,255,255,.35) 0 2px, transparent 3px); animation: psfx-pulse 3s ease-in-out infinite; }
    /* Dragon: spinning scale-light + shimmer */
    .psfx-mb[data-psfx-type="Dragon"]::before { left: -50%; top: -150%; width: 200%; height: 400%; background: conic-gradient(transparent, rgba(110,130,255,.55), transparent 30%, rgba(170,90,255,.5), transparent 65%); animation: psfx-spin 3s linear infinite; }
    .psfx-mb[data-psfx-type="Dragon"]::after { inset: 0; background: repeating-linear-gradient(60deg, rgba(255,255,255,.1) 0 5px, transparent 5px 10px); animation: psfx-slide 3s linear infinite; }
    /* Dark: creeping shadow + pulsing vignette */
    .psfx-mb[data-psfx-type="Dark"]::before { inset: 0; background: radial-gradient(ellipse 40px 18px at 20% 90%, rgba(0,0,0,.6), transparent 70%), radial-gradient(ellipse 50px 22px at 75% 15%, rgba(0,0,0,.55), transparent 70%); background-size: 130px 100%; animation: psfx-slide 6s linear infinite; }
    .psfx-mb[data-psfx-type="Dark"]::after { inset: 0; box-shadow: inset 0 0 14px 4px rgba(0,0,0,.75); animation: psfx-pulse 2.2s ease-in-out infinite; }
    /* Steel: chamfered corners, rivets, shine sweep */
    .psfx-mb[data-psfx-type="Steel"] { clip-path: polygon(5px 0, calc(100% - 5px) 0, 100% 5px, 100% calc(100% - 5px), calc(100% - 5px) 100%, 5px 100%, 0 calc(100% - 5px), 0 5px); }
    .psfx-mb[data-psfx-type="Steel"]::before { top: 0; bottom: 0; left: 0; width: 40%; background: linear-gradient(115deg, transparent 30%, rgba(255,255,255,.65) 50%, transparent 70%); animation: psfx-shine 2.2s ease-in-out infinite; }
    .psfx-mb[data-psfx-type="Steel"]::after { inset: 0; background: radial-gradient(circle at 7px 7px, rgba(255,255,255,.7) 0 1.5px, transparent 2.2px), radial-gradient(circle at calc(100% - 7px) 7px, rgba(255,255,255,.7) 0 1.5px, transparent 2.2px), radial-gradient(circle at 7px calc(100% - 7px), rgba(255,255,255,.7) 0 1.5px, transparent 2.2px), radial-gradient(circle at calc(100% - 7px) calc(100% - 7px), rgba(255,255,255,.7) 0 1.5px, transparent 2.2px); }
    /* Fairy: pink sparkles + soft glow */
    .psfx-mb[data-psfx-type="Fairy"]::before { inset: 0; background: radial-gradient(circle, #fff 0 1.3px, rgba(255,150,220,.6) 2.4px, transparent 4px) 18% 30% / 40px 30px, radial-gradient(circle, #fff 0 1px, rgba(255,150,220,.6) 2px, transparent 3.5px) 62% 70% / 46px 34px; animation: psfx-twinkle 1.4s ease-in-out infinite; }
    .psfx-mb[data-psfx-type="Fairy"]::after { inset: 0; background: radial-gradient(circle, rgba(255,170,230,.4), transparent 70%); animation: psfx-pulse 2.4s ease-in-out infinite; }

    /* ---------- strong moves: gold tint, glow, slightly bigger ---------- */
    .movemenu button.psfx-mb.psfx-strong {
      scale: 1.07; z-index: 3;
      filter: sepia(.4) saturate(1.35) brightness(1.12);
      box-shadow: 0 0 10px 3px rgba(255,205,60,.85), inset 0 0 18px 4px rgba(255,200,40,.6) !important;
      outline: 1px solid #ffd54a; text-shadow: 0 0 6px rgba(255,225,110,.95);
    }
  `;
  document.head.appendChild(style);

  const IMMUNE_ABILITY = { levitate: "ground", flashfire: "fire", waterabsorb: "water", stormdrain: "water", dryskin: "water", voltabsorb: "electric", lightningrod: "electric", motordrive: "electric", sapsipper: "grass", eartheater: "ground", wellbakedbody: "fire" };

  function pickAttacker(b, name) {
    const slots = (b.mySide?.active || []).map((m, i) => ({ m, i })).filter(x => alive(x.m));
    if (!slots.length) return null;
    const mid = toID(name);
    const withMove = slots.filter(({ m }) => serverOf(b, m)?.moves?.some(x => { const a = toID(x); return a === mid || (a.startsWith("hiddenpower") && mid.startsWith("hiddenpower")); }));
    const chosen = withMove[0] || slots[0];
    return { mon: chosen.m, srv: serverOf(b, chosen.m) };
  }

  // returns { count, reasons } for the best-case target, or null if not an attacking move
  function advantages(b, atk, mv) {
    if (!mv || mv.category === "Status") return null;
    const foes = (opponentSide(b)?.active || []).filter(alive);
    if (!foes.length) return null;
    const { mon, srv } = atk;
    const id = toID(mv.id || mv.name), mt = toID(mv.type);
    const asp = species(mon.speciesForme || mon.name);
    const aTypes = (asp?.types || []).map(toID);
    const aAbility = toID(srv?.ability || srv?.baseAbility || mon.ability);
    const aItem = toID(srv?.item);
    const wx = toID(b.weather), terr = terrainOf(b);
    const tera = mon.terastallized && mon.terastallized !== "Stellar" ? toID(mon.terastallized) : null;

    const stab = aTypes.includes(mt) || tera === mt;
    const weatherBoost = (/^(raindance|primordialsea)$/.test(wx) && mt === "water") || (/^(sunnyday|desolateland)$/.test(wx) && mt === "fire");
    const aGround = !aTypes.includes("flying") && !(tera === "flying") && aAbility !== "levitate" && aItem !== "airballoon";
    const terrainBoost = aGround && ((terr === "electric" && mt === "electric") || (terr === "grassy" && mt === "grass") || (terr === "psychic" && mt === "psychic"));

    const rain = /^(raindance|primordialsea)$/.test(wx);
    const acc = mv.accuracy;
    let perfect = acc === true;
    if (!perfect && ["thunder", "hurricane", "bleakwindstorm", "wildboltstorm", "sandsearstorm"].includes(id) && rain) perfect = true;
    if (!perfect && id === "blizzard" && /^(snow|hail)$/.test(wx)) perfect = true;
    if (!perfect && aAbility === "noguard") perfect = true;
    const accOK = settings.accuracyMode === "all100" ? (perfect || (typeof acc === "number" && acc >= 100)) : perfect;

    const aKey = id === "bodypress" ? "def" : (mv.category === "Physical" ? "atk" : "spa");
    const defCat = /^(psyshock|psystrike|secretsword)$/.test(id) ? "Physical" : mv.category;
    const dKey = defCat === "Physical" ? "def" : "spd";

    let best = null;
    for (const foe of foes) {
      const reasons = [];
      const fsp = species(foe.speciesForme || foe.name);
      const fTypes = typesOf(foe, fsp);
      const fAbility = toID(foe.ability);
      const ignoreAb = ["moldbreaker", "teravolt", "turboblaze"].includes(aAbility);
      let eff = typeMult(mv.type, fTypes);
      if (!ignoreAb && IMMUNE_ABILITY[fAbility] === mt) eff = 0;
      if (eff === 0) continue;

      const boosted = id === "foulplay" ? (foe.boosts?.atk || 0) > 0 : ((mon.boosts?.[aKey] || 0) > 0 || (foe.boosts?.[dKey] || 0) < 0);
      if (boosted) reasons.push("stat boost");
      if (terrainBoost) reasons.push("terrain");
      if (stab) reasons.push("STAB");
      if (weatherBoost) reasons.push("weather");
      if (eff >= 2) reasons.push(eff >= 4 ? "extremely effective" : "super effective");
      if (accOK || (noGuardFoe(foe))) reasons.push("accuracy");
      if (!best || reasons.length > best.count) best = { count: reasons.length, reasons, foe: foe.name };
    }
    return best;
  }
  const noGuardFoe = foe => toID(foe.ability) === "noguard";

  const lastExplain = [];
  function tickMoves() {
    const room = currentRoom();
    const b = room?.battle;
    lastExplain.length = 0;
    const btns = [...document.querySelectorAll('.movemenu button.movebutton, .movemenu button[data-cmd^="/move "]')];
    for (const btn of btns) {
      if (btn.offsetParent === null) continue;
      if (!settings.anim || btn.disabled) {
        btn.classList.remove("psfx-mb", "psfx-strong");
        btn.removeAttribute("data-psfx-type");
        continue;
      }
      const name = btn.getAttribute("data-move") || btn.firstChild?.textContent?.trim();
      let mv = null;
      try { mv = name ? moveData(name) : null; } catch {}
      const type = mv?.type || btn.querySelector("small.type")?.textContent?.trim();
      if (!btn.classList.contains("psfx-mb")) btn.classList.add("psfx-mb");
      if (type && btn.getAttribute("data-psfx-type") !== type) btn.setAttribute("data-psfx-type", type);

      let strong = false;
      if (settings.glow && b?.mySide && mv) {
        try {
          const atk = pickAttacker(b, name);
          const adv = atk ? advantages(b, atk, mv) : null;
          strong = !!adv && adv.count >= 3;   // golden = 3+ advantages
          if (adv) lastExplain.push({ move: name, count: adv.count, reasons: adv.reasons.join(", "), vs: adv.foe });
        } catch (e) { console.warn("[PSFX] glow error:", e); }
      }
      if (btn.classList.contains("psfx-strong") !== strong) btn.classList.toggle("psfx-strong", strong);
    }
  }
  const moveTimer = setInterval(() => { try { tickMoves(); } catch (e) { console.warn("[PSFX] moves error:", e); } }, 250);

  // ---------------- public API ----------------
  raf = requestAnimationFrame(renderBadges);
  window.PSFXOrder = {
    set(o = {}) { if ("show" in o) settings.show = !!o.show; },
    debug() {
      const b = currentRoom()?.battle;
      const st = b?.__psfxSpd;
      console.log("[PSFX] order debug", {
        battleFound: !!b, hooked: b ? hooked.has(b) : false, moveEventsSeen: st?.events || 0, turn: b?.turn,
        labels: [...labels].map(([id, l]) => `${id}: ${l.text}`),
        bounds: st ? [...st.bounds].map(([id, v]) => `${id}: ${Math.round(v.lo)}..${v.hi === Infinity ? "inf" : Math.round(v.hi)}`) : [],
      });
    },
    stop() {
      stopped = true; cancelAnimationFrame(raf); clearInterval(labelTimer);
      badges.forEach(e => e.remove()); badges.clear();
    },
  };
  window.PSFXMoves = {
    set(o = {}) { Object.assign(settings, o); if (!settings.anim) tickMoves(); },
    explain() { console.table(lastExplain); return lastExplain.slice(); },
    stop() {
      clearInterval(moveTimer);
      document.querySelectorAll(".movemenu button.psfx-mb").forEach(b => { b.classList.remove("psfx-mb", "psfx-strong"); b.removeAttribute("data-psfx-type"); });
      style.remove();
    },
  };
  console.log("[PSFX] Speed order badges + move effects ready.");
})();

// ============================================================
//  PSFX Part 5: trainer rank badges (Poke Ball -> Great -> Ultra -> Master -> Champion)
//
//  A ball inside a black ring sits above each trainer's avatar in the battle sidebars.
//  Every WIN fills one ring section; filling them all moves you up a tier.
//  Every LOSS empties one section (reaching a new tier is a safeguard: at 0 sections a loss does nothing,
//  you never drop a tier). Champion (gold ball) is permanent.
//     Poke Ball 3 sections | Great Ball 4 | Ultra Ball 5 | Master Ball 6 | Champion (gold)
//
//  Your rank is saved in this browser (localStorage). Nothing is posted in chat by default.
//  Opponent ranks: if the other player has turned on PSFXRank.set({ share: true }), their "[psfx:tier.sections]" chat tag
//  is read (and hidden) by your mod and their badge shows. Turning share on for yourself makes the mod post that tag at the
//  start of each battle, and people without the mod will see it. Ranks are self-reported.
//
//  Main menu: a big badge panel shows on Showdown's main menu, right of the middle (drag it to move it).
//  Settings:  PSFXRank.set({ show: true, share: true, menu: true, menuSize: 120, size: 38, overlap: 8, dx: 0, dy: 0 })
//  Tools:     PSFXRank.get()  .setRank(tier, filled)  .win()  .lose()  .reset()
//             PSFXRank.previewOpp(tier, filled)  .resetMenu()  .debug()
//             (tier 0 = Poke, 1 = Great, 2 = Ultra, 3 = Master, 4 = Champion)
// ============================================================
(() => {
  try { window.PSFXRank?.stop?.(); } catch {}
  document.getElementById("psfx-rank-style")?.remove();
  document.querySelectorAll(".psfx-rank").forEach(e => e.remove());

  const settings = { show: true, share: false, size: 38, overlap: 8, dx: 0, dy: 0, menu: true, menuSize: 120 };   // share: false = never posts anything in chat
  const STORE = "psfx-rank-v1";
  const TIERS = [
    { name: "Poké Ball",   sections: 3, color: "#ff5a5a" },
    { name: "Great Ball",  sections: 4, color: "#4f8cff" },
    { name: "Ultra Ball",  sections: 5, color: "#ffd23a" },
    { name: "Master Ball", sections: 6, color: "#c77dff" },
    { name: "Champion",    sections: 0, color: "#ffc933" },
  ];
  const CHAMP = TIERS.length - 1;
  const toID = s => String(s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");

  // <pure>
  const clean = r => {
    const tier = Math.max(0, Math.min(CHAMP, Math.floor(Number(r?.tier)) || 0));
    if (tier === CHAMP) return { tier, filled: 0 };
    const filled = Math.max(0, Math.min(TIERS[tier].sections - 1, Math.floor(Number(r?.filled)) || 0));
    return { tier, filled };
  };
  const afterWin = r => {
    if (r.tier === CHAMP) return r;                       // champion never changes
    const filled = r.filled + 1;
    if (filled >= TIERS[r.tier].sections) return { tier: r.tier + 1, filled: 0 };   // new tier starts empty
    return { tier: r.tier, filled };
  };
  const afterLoss = r => {
    if (r.tier === CHAMP) return r;                       // champion never changes
    return { tier: r.tier, filled: Math.max(0, r.filled - 1) };   // at 0 nothing happens: no demotion
  };

  const f2 = n => Math.round(n * 100) / 100;
  function sectorPath(cx, cy, R, a0, a1) {                // angles in degrees, 0 = up, clockwise
    const p = a => { const t = (a - 90) * Math.PI / 180; return [cx + R * Math.cos(t), cy + R * Math.sin(t)]; };
    const [x0, y0] = p(a0), [x1, y1] = p(a1);
    return `M${cx} ${cy}L${f2(x0)} ${f2(y0)}A${R} ${R} 0 ${a1 - a0 > 180 ? 1 : 0} 1 ${f2(x1)} ${f2(y1)}Z`;
  }

  function ballMarkup(tier) {
    const c = 22, r = 10.5;
    const top = `M${c - r} ${c}A${r} ${r} 0 0 1 ${c + r} ${c}Z`;
    const bottom = `M${c - r} ${c}A${r} ${r} 0 0 0 ${c + r} ${c}Z`;
    const topFill = ["#e53935", "#2f6fe0", "#2c2c36", "#7b3fb8", "#ffcf3f"][tier];
    const botFill = tier === CHAMP ? "#f2b50a" : "#f4f4f4";
    const band = tier === CHAMP ? "#7a4f00" : "#202020";
    let deco = "";
    if (tier === 1) deco = `<ellipse cx="16.6" cy="16.8" rx="1.8" ry="3.2" transform="rotate(-38 16.6 16.8)" fill="#e53935"/><ellipse cx="27.4" cy="16.8" rx="1.8" ry="3.2" transform="rotate(38 27.4 16.8)" fill="#e53935"/>`;
    if (tier === 2) deco = `<rect x="14.8" y="14.4" width="2.6" height="4" rx=".6" transform="rotate(-25 16.1 16.4)" fill="#ffd23a"/><rect x="26.6" y="14.4" width="2.6" height="4" rx=".6" transform="rotate(25 27.9 16.4)" fill="#ffd23a"/><rect x="20.6" y="12" width="2.8" height="3.2" rx=".6" fill="#ffd23a"/>`;
    if (tier === 3) deco = `<circle cx="16.4" cy="16.9" r="2.1" fill="#ff7bbf"/><circle cx="27.6" cy="16.9" r="2.1" fill="#ff7bbf"/><text x="22" y="17.6" font-size="6.5" font-weight="700" font-family="Arial,sans-serif" fill="#fff" text-anchor="middle">M</text>`;
    if (tier === CHAMP) deco = `<ellipse cx="17" cy="16" rx="3.4" ry="1.7" transform="rotate(-35 17 16)" fill="#fff" opacity=".55"/>`;
    return `<path d="${top}" fill="${topFill}"/><path d="${bottom}" fill="${botFill}"/>${deco}` +
      `<rect x="${c - r}" y="${c - 1.4}" width="${2 * r}" height="2.8" fill="${band}"/>` +
      `<circle cx="${c}" cy="${c}" r="3.7" fill="${tier === CHAMP ? "#ffe27a" : "#fff"}" stroke="${band}" stroke-width="1.6"/>` +
      `<circle cx="${c}" cy="${c}" r="${r}" fill="none" stroke="${band}" stroke-width="1.4"/>`;
  }

  function badgeSvg(tier, filled) {
    const t = TIERS[tier];
    let ring = "";
    if (tier === CHAMP) {
      ring = `<circle cx="22" cy="22" r="20" fill="#2a1d00" stroke="#ffd54a" stroke-width="2.4"/>`;
    } else {
      const n = t.sections, step = 360 / n, gap = 5;
      ring = `<circle cx="22" cy="22" r="21" fill="#2b3050"/>`;      // light rim + light lines between sections
      for (let i = 0; i < n; i++) {
        const on = i < filled;
        ring += `<path d="${sectorPath(22, 22, 20, i * step + gap / 2, (i + 1) * step - gap / 2)}" fill="${on ? t.color : "#07080d"}"` +
                `${on ? ` stroke="rgba(255,255,255,.4)" stroke-width=".8"` : ""}/>`;
      }
    }
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 44 44">${ring}${ballMarkup(tier)}</svg>`;
  }
  // </pure>

  function load() { try { return clean(JSON.parse(localStorage.getItem(STORE))); } catch { return clean(null); } }
  function save() { try { localStorage.setItem(STORE, JSON.stringify(rank)); } catch {} }
  let rank = load();

  // ---------------- client helpers ----------------
  const userId = () => toID(window.PS?.user?.name ?? window.app?.user?.get?.("name") ?? "");
  const visibleScene = () => [...document.querySelectorAll(".innerbattle")].find(s => s.offsetParent !== null) || null;
  const roomEl = r => r?.el || r?.$el?.[0] || null;
  const battleRooms = () => Object.values(window.PS?.rooms || window.app?.rooms || {}).filter(r => r?.battle && r?.id);
  const sidesOf = b => (Array.isArray(b?.sides) ? b.sides : []).filter(Boolean);
  function playersOf(b) {
    const u = userId();
    const sides = sidesOf(b);
    const mine = u ? sides.find(s => toID(s.name) === u) : null;
    const opp = mine ? sides.find(s => s !== mine && s.name) : null;
    return { mine, opp };
  }
  function currentRoom() {
    const ps = window.PS;
    const scene = visibleScene();
    if (ps?.rooms && scene) {
      for (const r of Object.values(ps.rooms)) {
        const el = roomEl(r);
        if (r?.battle && el?.contains?.(scene)) return r;
      }
    }
    return ps?.room || ps?.curRoom || null;
  }

  // ---------------- battle result / sharing ----------------
  const live = new Set();       // battles this mod saw in progress (only these can change your rank)
  const counted = new Set();    // battles already counted
  const sent = new Set();       // battles where we sent our tag
  const tries = new Map();
  const oppRanks = new Map();   // room id -> opponent's rank
  const seenLines = new WeakSet();

  // Reads the battle log lines "<Name> won the battle!" / "Tie between ..." straight from the room's text.
  // User chat lines contain a .username, so someone typing that sentence can't change your rank.
  function resultOf(room, mine, opp) {
    const el = roomEl(room);
    if (!el) return null;
    const names = new Set([toID(mine.name), toID(opp.name)]);
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    let found = null;
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      const v = n.nodeValue;
      if (!v || !(v.includes("won the battle") || /tie between|ended in a tie/i.test(v))) continue;
      const line = n.parentElement?.closest("div");
      if (!line || line.querySelector(".username")) continue;
      const text = (line.textContent || "").trim();
      const m = text.match(/^(.+?) won the battle!?$/i);
      if (m && names.has(toID(m[1]))) found = { winner: toID(m[1]) };
      else if (/^tie between|ended in a tie/i.test(text)) found = { tie: true };
    }
    return found;
  }

  function sendChat(room, text) {
    try { if (typeof room.send === "function") { room.send(text); return true; } } catch {}
    try { if (window.PS?.send) { window.PS.send(`${room.id}|${text}`); return true; } } catch {}
    try { if (window.app?.send) { window.app.send(text, room.id); return true; } } catch {}
    return false;
  }

  function scanChat(room, mine, opp) {
    const el = roomEl(room);
    if (!el) return;
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      const v = n.nodeValue;
      if (!v || !v.includes("[psfx:")) continue;
      const m = v.match(/\[psfx:(\d)\.(\d+)\]/);
      if (!m) continue;
      const parent = n.parentElement;
      let line = parent?.closest(".chat") || parent?.closest("div");
      if (!line || (line.textContent || "").length > 300) line = parent;
      if (!line || seenLines.has(line)) continue;
      seenLines.add(line);
      line.style.setProperty("display", "none", "important");            // hide the tag line (mine and theirs)
      const un = line.querySelector(".username");
      const who = toID(un?.getAttribute?.("data-name") || un?.textContent || line.querySelector("strong")?.textContent || "");
      if (who && who === toID(opp.name)) oppRanks.set(room.id, clean({ tier: m[1], filled: m[2] }));
    }
  }

  function setRank(next, why) {
    const changed = next.tier !== rank.tier || next.filled !== rank.filled;
    rank = next;
    save();
    if (changed) console.log(`[PSFX] Rank (${why}): ${TIERS[rank.tier].name}${rank.tier === CHAMP ? "" : ` ${rank.filled}/${TIERS[rank.tier].sections}`}`);
  }

  function tick() {
    for (const room of battleRooms()) {
      const b = room.battle;
      const { mine, opp } = playersOf(b);
      if (!mine || !opp) continue;
      scanChat(room, mine, opp);
      if (counted.has(room.id)) continue;

      const ended = b.ended === true;
      let res = resultOf(room, mine, opp);
      if (!res && ended) {
        // fallback: the client says it's over but we couldn't read the line; decide by who ran out of Pokémon
        const out = sd => Array.isArray(sd.pokemon) && sd.pokemon.length > 0 && sd.pokemon.every(p => p && (p.fainted || p.hp === 0));
        if (out(opp) && !out(mine)) res = { winner: toID(mine.name) };
        else if (out(mine) && !out(opp)) res = { winner: toID(opp.name) };
      }

      if (!res) {
        if (ended) continue;
        live.add(room.id);
        if (settings.share && !sent.has(room.id) && (tries.get(room.id) || 0) < 4) {
          tries.set(room.id, (tries.get(room.id) || 0) + 1);
          if (sendChat(room, `[psfx:${rank.tier}.${rank.filled}]`)) sent.add(room.id);
        }
      } else if (live.has(room.id)) {
        counted.add(room.id);
        if (res.tie) console.log("[PSFX] Rank: tie, no change");
        else if (res.winner === toID(mine.name)) setRank(afterWin(rank), "win");
        else setRank(afterLoss(rank), "loss");
      }
    }
  }
  const timer = setInterval(() => { try { tick(); } catch (e) { console.warn("[PSFX] rank error:", e); } }, 400);

  // ---------------- UI ----------------
  const style = document.createElement("style");
  style.id = "psfx-rank-style";
  style.textContent = `
    .psfx-rank { position: absolute; z-index: 2147483000; pointer-events: auto; filter: drop-shadow(0 1px 2px rgba(0,0,0,.75)); }
    .psfx-rank svg { width: 100%; height: 100%; display: block; }
    .psfx-rank.pop svg { animation: psfx-rank-pop .9s ease-out; }
    .psfx-rank.champ { animation: psfx-rank-champ 2.4s ease-in-out infinite; }
    .psfx-rank-menu {
      position: fixed; z-index: 90; display: none; text-align: center; cursor: grab; user-select: none; touch-action: none;
      padding: 10px 14px 9px; border-radius: 14px; background: rgba(14,18,34,.82); border: 1px solid rgba(160,185,255,.3);
      color: #fff; font: 12px/1.3 Arial, sans-serif; text-shadow: 0 1px 2px #000; box-shadow: 0 4px 18px rgba(0,0,0,.45);
    }
    .psfx-rank-menu:active { cursor: grabbing; }
    .psfx-rank-menu .ball { margin: 0 auto 4px; filter: drop-shadow(0 2px 4px rgba(0,0,0,.6)); }
    .psfx-rank-menu.champ .ball { animation: psfx-rank-champ 2.4s ease-in-out infinite; }
    .psfx-rank-menu .name { font-size: 15px; font-weight: bold; }
    .psfx-rank-menu .sub { opacity: .75; font-size: 11px; margin-top: 1px; }
    @keyframes psfx-rank-pop { 0% { transform: scale(1); } 30% { transform: scale(1.4); } 100% { transform: scale(1); } }
    @keyframes psfx-rank-champ {
      0%,100% { filter: drop-shadow(0 0 3px rgba(255,200,60,.8)); }
      50%     { filter: drop-shadow(0 0 9px rgba(255,225,110,1)); }
    }
  `;
  document.head.appendChild(style);

  const badges = new Map();   // "me" / "opp" -> element
  let raf = 0, stopped = false;

  function renderBadges() {
    const scene = visibleScene();
    const used = new Set();
    const room = scene ? currentRoom() : null;
    const { mine, opp } = room?.battle ? playersOf(room.battle) : {};
    if (scene && settings.show && mine) {
      const host = scene.parentElement || scene;
      if (getComputedStyle(host).position === "static") host.style.position = "relative";
      const hr = host.getBoundingClientRect();
      const k = hr.width / (host.offsetWidth || hr.width || 1);
      for (const t of scene.querySelectorAll(".trainer")) {
        const nm = toID(t.querySelector("strong")?.textContent);
        if (!nm) continue;
        let which = null, data = null;
        if (nm === toID(mine.name)) { which = "me"; data = rank; }
        else if (opp && nm === toID(opp.name)) { which = "opp"; data = oppRanks.get(room.id) || null; }
        if (!which || !data) continue;
        const target = t.querySelector(".trainersprite") || t;
        const r = target.getBoundingClientRect();
        if (!r.width || !r.height) continue;

        let bd = badges.get(which);
        if (!bd || bd.parentElement !== host) {
          bd?.remove();
          bd = document.createElement("div");
          bd.className = "psfx-rank";
          host.appendChild(bd);
          badges.set(which, bd);
        }
        const key = `${data.tier}.${data.filled}`;
        if (bd._key !== key) {
          const first = bd._key == null;
          bd._key = key;
          bd.innerHTML = badgeSvg(data.tier, data.filled);
          const tr = TIERS[data.tier];
          bd.title = `${which === "me" ? "You" : "Opponent"}: ${tr.name}${data.tier === CHAMP ? "" : ` (${data.filled}/${tr.sections})`}`;
          bd.classList.toggle("champ", data.tier === CHAMP);
          if (!first) { bd.classList.remove("pop"); void bd.offsetWidth; bd.classList.add("pop"); }
        }
        const size = settings.size;
        const left = (r.left + r.width / 2 - hr.left) / k - size / 2 + settings.dx;
        const top = Math.max(2, (r.top - hr.top) / k - size + settings.overlap + settings.dy);
        bd.style.left = left + "px";
        bd.style.top = top + "px";
        bd.style.width = size + "px";
        bd.style.height = size + "px";
        used.add(which);
      }
    }
    for (const [id, bd] of badges) if (!used.has(id)) { bd.remove(); badges.delete(id); }
  }

  // ---------------- main-menu rank panel (drag it to move it; position is remembered) ----------------
  const MENU_STORE = "psfx-rank-menu-v1";
  const MENU_DEFAULT = { x: 0.64, y: 0.42 };           // fractions of the main-menu area: a bit right of the middle
  let menuPos = (() => {
    try { const q = JSON.parse(localStorage.getItem(MENU_STORE)); if (q && Number.isFinite(q.x) && Number.isFinite(q.y)) return { x: q.x, y: q.y }; } catch {}
    return { ...MENU_DEFAULT };
  })();
  let menuEl = null, menuKey = "", dragging = false;

  function menuAnchor() {
    for (const sel of [".mainmenuwrapper", ".mainmenu", "#mainmenu"]) {
      const e = [...document.querySelectorAll(sel)].find(x => x.offsetParent !== null && x.getBoundingClientRect().width > 200);
      if (e) return e.getBoundingClientRect();
    }
    const id = window.PS?.room?.id ?? window.app?.curRoom?.id;
    if (id === "" && !visibleScene()) return { left: 0, top: 0, width: window.innerWidth, height: window.innerHeight };
    return null;
  }

  function ensureMenu() {
    if (menuEl && menuEl.isConnected) return menuEl;
    menuEl = document.createElement("div");
    menuEl.className = "psfx-rank-menu";
    menuEl.innerHTML = `<div class="ball"></div><div class="name"></div><div class="sub"></div>`;
    document.body.appendChild(menuEl);
    menuEl.addEventListener("pointerdown", e => {
      dragging = true;
      try { menuEl.setPointerCapture(e.pointerId); } catch {}
      e.preventDefault();
    });
    menuEl.addEventListener("pointermove", e => {
      if (!dragging) return;
      const a = menuAnchor();
      if (!a || !a.width || !a.height) return;
      menuPos = {
        x: Math.max(0.05, Math.min(0.95, (e.clientX - a.left) / a.width)),
        y: Math.max(0.05, Math.min(0.95, (e.clientY - a.top) / a.height)),
      };
    });
    const end = () => {
      if (!dragging) return;
      dragging = false;
      try { localStorage.setItem(MENU_STORE, JSON.stringify(menuPos)); } catch {}
    };
    menuEl.addEventListener("pointerup", end);
    menuEl.addEventListener("pointercancel", end);
    return menuEl;
  }

  function renderMenu() {
    const a = settings.menu && settings.show ? menuAnchor() : null;
    if (!a) { if (menuEl) menuEl.style.display = "none"; return; }
    const el = ensureMenu();
    const t = TIERS[rank.tier];
    const key = `${rank.tier}.${rank.filled}.${settings.menuSize}`;
    if (key !== menuKey) {
      menuKey = key;
      const ball = el.querySelector(".ball");
      ball.innerHTML = badgeSvg(rank.tier, rank.filled);
      ball.style.width = ball.style.height = settings.menuSize + "px";
      el.querySelector(".name").textContent = t.name;
      el.querySelector(".sub").textContent = rank.tier === CHAMP
        ? "Rank locked in"
        : `${rank.filled}/${t.sections} filled · ${t.sections - rank.filled} win${t.sections - rank.filled === 1 ? "" : "s"} to rank up`;
      el.classList.toggle("champ", rank.tier === CHAMP);
    }
    el.style.display = "block";
    const w = el.offsetWidth, h = el.offsetHeight;
    el.style.left = Math.max(4, Math.min(window.innerWidth - w - 4, a.left + a.width * menuPos.x - w / 2)) + "px";
    el.style.top = Math.max(4, Math.min(window.innerHeight - h - 4, a.top + a.height * menuPos.y - h / 2)) + "px";
  }

  function render() {
    if (stopped) return;
    raf = requestAnimationFrame(render);
    try { renderBadges(); } catch (e) { console.warn("[PSFX] rank badge error:", e); }
    try { renderMenu(); } catch (e) { console.warn("[PSFX] rank menu error:", e); }
  }
  raf = requestAnimationFrame(render);

  const describe = r => `${TIERS[r.tier].name}${r.tier === CHAMP ? "" : ` ${r.filled}/${TIERS[r.tier].sections}`}`;
  window.PSFXRank = {
    get() { return { ...rank, name: TIERS[rank.tier].name, text: describe(rank) }; },
    set(o = {}) { Object.assign(settings, o); },
    setRank(tier = 0, filled = 0) { setRank(clean({ tier, filled }), "manual"); },
    win() { setRank(afterWin(rank), "test win"); },
    lose() { setRank(afterLoss(rank), "test loss"); },
    reset() { setRank(clean(null), "reset"); },
    resetMenu() { menuPos = { ...MENU_DEFAULT }; try { localStorage.setItem(MENU_STORE, JSON.stringify(menuPos)); } catch {} },
    previewOpp(tier = 1, filled = 2) {
      const r = currentRoom();
      if (r?.id) oppRanks.set(r.id, clean({ tier, filled }));
      else console.log("[PSFX] previewOpp: no battle room found");
    },
    debug() {
      const rooms = battleRooms().map(r => {
        const { mine, opp } = playersOf(r.battle);
        return { id: r.id, me: mine?.name, opponent: opp?.name, endedFlag: r.battle.ended, live: live.has(r.id), counted: counted.has(r.id), sentTag: sent.has(r.id), result: mine && opp ? resultOf(r, mine, opp) : null, oppRank: oppRanks.get(r.id) || null };
      });
      const scene = visibleScene();
      console.log("[PSFX] rank debug", {
        user: userId(), rank: describe(rank), menuAnchor: !!menuAnchor(), rooms,
        trainers: scene ? [...scene.querySelectorAll(".trainer")].map(t => ({ name: t.querySelector("strong")?.textContent || null, hasSprite: !!t.querySelector(".trainersprite"), parent: t.parentElement?.className })) : "no visible scene",
      });
    },
    stop() {
      stopped = true; cancelAnimationFrame(raf); clearInterval(timer);
      badges.forEach(e => e.remove()); badges.clear();
      menuEl?.remove();
      style.remove();
    },
  };
  console.log("[PSFX] Rank badges ready:", describe(rank));
})();