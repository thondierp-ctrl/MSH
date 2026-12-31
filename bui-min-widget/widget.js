const settingsOf = ctx => ctx.settings ?? Object.fromEntries(Object.entries(widget.settings).map(([key, s]) => [key, s.default]));
const INK = { light: "#111827", dark: "#F3F4F6" }, GRAY = { light: "#111827B3", dark: "#F3F4F6B3" }, BG = { light: "#FFFFFF", dark: "#121419" }, WELL = { light: "#E4E7EC", dark: "#2A2E38" }, WHITE = "#FFFFFF";
// US EPA PM2.5 bands: upper limit, word, sign color (white ink passes on each)
const BANDS = [[9, "Tốt", "#15803D"], [35.4, "Trung bình", "#8A5A06"], [55.4, "Kém", "#B93D0A"], [125.4, "Xấu", "#B91C1C"], [225.4, "Rất xấu", "#7E22CE"], [Infinity, "Nguy hại", "#7F1D1D"]];
const bandOf = v => BANDS.find(b => v <= b[0] + 0.05);
const FULL = { maxWidth: "infinity", maxHeight: "infinity" };
const LEFT = { maxWidth: "infinity", frameAlign: "leading" };
const t = (s, font, weight = "regular", o = {}) => Text(String(s), { font, weight, color: INK, lineLimit: 1, ...o });
const gray = (s, font = 13, o = {}) => t(s, font, "regular", { color: GRAY, ...o });

const nowIndex = (d, now) => { let i = 0; for (let k = 0; k < d.at.length; k++) if (d.at[k] <= now && d.pm[k] != null) i = k; return i; };
const view = ctx => {
  const d = ctx.state.d;
  if (!d) return null;
  const i = nowIndex(d, ctx.now), pm = d.pm[i], band = bandOf(pm);
  const unit = d.unit === "fahrenheit" ? "°F" : "°C";
  return { d, i, pm: Math.round(pm), word: band[1], color: band[2], temp: d.temp == null ? "–" : Math.round(d.temp) + unit, place: d.place || "Tại đây" };
};
const hourOf = (ctx, ms) => new Intl.DateTimeFormat("vi-VN", { hour: "2-digit", hourCycle: "h23", timeZone: ctx.state.d.zone ?? ctx.timeZone }).format(new Date(ms)).replace(/\D/g, "") + "h";
const dayKey = (ctx, ms) => new Intl.DateTimeFormat("en-CA", { timeZone: ctx.state.d.zone ?? ctx.timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date(ms));

// The motif: a station sign in the color of the level
const sign = (v, o, big = 48) => VStack({ align: "leading", spacing: 0, padding: 12, background: v.color, cornerRadius: 16, frameAlign: "leading", ...o },
  t("PM2.5 µg/m³", 13, "semibold", { color: WHITE }),
  Spacer({ minLength: 0 }),
  t(v.pm, big, "bold", { color: WHITE, accentable: true, contentTransition: "numericText", minScale: 0.6 }),
  t(v.word, 15, "semibold", { color: WHITE, minScale: 0.8 }));
const refresh = () => Button({ action: "refresh" }, Icon("arrow-clockwise", { label: "Tải lại", font: 17, color: GRAY, width: 32, height: 32, frameAlign: "topTrailing" }));
const outside = v => VStack({ align: "leading", spacing: 2, ...LEFT },
  t(v.place, 15, "semibold", { minScale: 0.8, ...LEFT }),
  t(v.temp, 28, "bold", { contentTransition: "numericText" }),
  gray("Ngoài trời", 15));

// 12 hours back to 12 hours ahead
const bars = (ctx, v, height) => {
  const data = [];
  for (let k = v.i - 11; k <= v.i + 12; k++) {
    const y = v.d.pm[k];
    if (y == null) continue;
    data.push({ x: "h" + k, y: Math.round(y), color: k > v.i ? { color: bandOf(y)[2], opacity: 0.4 } : bandOf(y)[2] });
  }
  return Chart({ type: "bar", data, color: v.color, xAxis: false, yAxis: false, height, maxWidth: "infinity", barWidth: 0.7 });
};
const axis = () => HStack({ spacing: 0, maxWidth: "infinity" }, gray("12 giờ trước"), Spacer(), gray("Bây giờ"), Spacer(), gray("12 giờ tới"));

// Highest PM2.5 of today and the next 2 days
const days = (ctx, v) => {
  const keys = [0, 1, 2].map(n => dayKey(ctx, ctx.now + n * 86400000));
  return HStack({ spacing: 8, maxWidth: "infinity" }, keys.map((key, n) => {
    let top = null;
    v.d.at.forEach((ms, k) => { if (v.d.pm[k] != null && dayKey(ctx, ms) === key) top = Math.max(top ?? 0, v.d.pm[k]); });
    return VStack({ align: "leading", spacing: 6, padding: { horizontal: 10, vertical: 8 }, background: WELL, cornerRadius: 12, ...LEFT },
      gray(["Max nay", "Max mai", "Max kia"][n], 13, { minScale: 0.8 }),
      t(top == null ? "–" : Math.round(top), 15, "bold"),
      t(top == null ? "–" : bandOf(top)[1], 13, "semibold", { minScale: 0.8 }));
  }));
};

const hourRows = (ctx, v, rowH, action) => List({ id: "hours", spacing: 0 },
  Header({ height: 32, padding: { trailing: action ? 32 : 0 } }, t("Những giờ tới", 17, "semibold", { minScale: 0.8, ...LEFT })),
  v.d.at.map((ms, k) => ({ ms, pm: v.d.pm[k] })).filter(h => h.ms > ctx.now && h.pm != null).slice(0, 12).map(h =>
    HStack({ spacing: 8, height: rowH, maxWidth: "infinity" },
      t(hourOf(ctx, h.ms), 15, "semibold", { width: 40, frameAlign: "leading" }),
      Circle({ fill: bandOf(h.pm)[2], width: 10, height: 10 }),
      gray(bandOf(h.pm)[1], 15, LEFT),
      t(Math.round(h.pm), 15, "semibold", { width: 48, frameAlign: "trailing", monospacedDigit: true, padding: { trailing: 4 } }))));

const rootProps = { containerBackground: BG, tint: INK, color: INK, ...FULL };

const column = (ctx, v, noRefresh, barH = 72) => VStack({ spacing: 0, ...FULL },
  HStack({ spacing: 12, height: 130, maxWidth: "infinity" },
    sign(v, { width: 142, height: 130 }),
    ZStack({ align: "topTrailing", ...FULL }, VStack({ align: "leading", spacing: 0, padding: { top: 4 }, ...FULL, frameAlign: "topLeading" }, outside(v)), noRefresh ? null : refresh())),
  Spacer({ minLength: 12 }),
  VStack({ spacing: 4, padding: { horizontal: 4 }, maxWidth: "infinity" }, bars(ctx, v, barH), axis()),
  Spacer({ minLength: 12 }),
  days(ctx, v));

widget = {
  layout: 2,
  settings: {
    location: { title: "Địa điểm", type: "text", default: "", reload: true },
  },
  perSettings: ["d"],
  initialState: { d: null },
  refreshMinutes: 30,
  async load(ctx) {
    const typed = (settingsOf(ctx).location || "").trim();
    let lat, lon, place;
    if (typed) {
      const g = await fetch("https://geocoding-api.open-meteo.com/v1/search?count=1&language=vi&name=" + encodeURIComponent(typed));
      if (!g.ok) throw new Error("HTTP " + g.status);
      const hit = (await g.json()).results?.[0];
      if (!hit) { ctx.state.d = null; return; }
      lat = hit.latitude; lon = hit.longitude; place = hit.name;
    } else {
      const here = await location.current({ maxAge: 600, place: true });
      lat = here.latitude; lon = here.longitude; place = here.place?.city ?? here.place?.name ?? "";
    }
    const at = "latitude=" + lat.toFixed(2) + "&longitude=" + lon.toFixed(2) + "&timezone=auto&timeformat=unixtime";
    const unit = ctx.units.temperature;
    const [a, w] = await Promise.all([
      fetch("https://air-quality-api.open-meteo.com/v1/air-quality?" + at + "&hourly=pm2_5&past_days=1&forecast_days=3"),
      fetch("https://api.open-meteo.com/v1/forecast?" + at + "&current=temperature_2m&temperature_unit=" + unit),
    ]);
    if (!a.ok) throw new Error("HTTP " + a.status + " air quality");
    const air = await a.json();
    if (!air.hourly?.pm2_5?.some(x => x != null)) throw new Error("no PM2.5");
    const weather = w.ok ? await w.json() : null;
    ctx.state.d = { place, unit, zone: air.timezone, temp: weather?.current?.temperature_2m ?? null, at: air.hourly.time.map(s => s * 1000), pm: air.hourly.pm2_5 };
  },
  actions: { async refresh(ctx) { await widget.load(ctx); } },
  leftOut: { small: ["refresh"] },
  timeline(ctx) {
    const next = Math.ceil((ctx.now + 1000) / 3600000) * 3600000;
    return Array.from({ length: 6 }, (_, i) => ({ at: next + i * 3600000, state: {} }));
  },
  render(ctx) {
    const v = view(ctx), f = ctx.family;
    if (!v) {
      return VStack({ ...rootProps, spacing: 8 },
        Icon("wind", { font: 34, color: GRAY }),
        t(ctx.loadError ? "Chưa có số liệu" : settingsOf(ctx).location ? "Không thấy địa điểm" : "Đang lấy vị trí", 15, "semibold", { minScale: 0.7 }),
        f === "small" ? null : Button({ action: "refresh" }, t("Tải lại", 15, "semibold", { padding: { horizontal: 16 }, height: 32, background: WELL, clip: "capsule" })));
    }
    if (f === "small") {
      return VStack({ ...rootProps, spacing: 8 },
        sign(v, { maxWidth: "infinity", height: 102 }, 34),
        HStack({ spacing: 6, padding: { horizontal: 4 }, maxWidth: "infinity" }, t(v.temp, 13, "semibold", { fixedSize: true }), gray(v.place, 13, { minScale: 0.8, ...LEFT })));
    }
    if (f === "medium") {
      return HStack({ ...rootProps, spacing: 12 },
        sign(v, { width: 142, maxHeight: "infinity" }),
        ZStack({ align: "topTrailing", ...FULL },
          VStack({ align: "leading", spacing: 0, padding: { vertical: 4 }, ...FULL },
            outside(v), Spacer({ minLength: 6 }), bars(ctx, v, 36)),
          refresh()));
    }
    if (f === "large") return VStack({ ...rootProps }, column(ctx, v));
    if (f === "extraWide") {
      return HStack({ ...rootProps, spacing: 32 },
        column(ctx, v, true),
        ZStack({ align: "topTrailing", ...FULL }, hourRows(ctx, v, 42, true), Button({ action: "refresh" }, Icon("arrow-clockwise", { label: "Tải lại", font: 17, color: GRAY, width: 32, height: 32, frameAlign: "trailing" }))));
    }
    return VStack({ ...rootProps, spacing: 8 },
      VStack({ height: 310, maxWidth: "infinity" }, column(ctx, v, false, 56)),
      VStack({ padding: { horizontal: 4 }, ...FULL }, hourRows(ctx, v, 34)));
  },
  extraWide: ctx => widget.render(ctx),
  lockScreen: {
    circular: ctx => { const v = view(ctx); return Gauge({ value: v ? Math.min(v.pm, 150) : 0, min: 0, max: 150, valueLabel: v ? String(v.pm) : "–", label: "PM2.5", style: "circular" }); },
    rectangular: ctx => { const v = view(ctx); return VStack({ align: "leading", spacing: 0, maxWidth: "infinity", frameAlign: "leading" },
      Text("PM2.5 " + (v ? v.pm + " µg/m³" : "–"), { font: 15, weight: "semibold", lineLimit: 1, minScale: 0.6 }),
      Text(v ? v.word : "Chưa có số liệu", { font: 15, lineLimit: 1 }),
      Text(v ? v.temp + " · " + v.place : "–", { font: 15, lineLimit: 1, color: "secondary" })); },
    inline: ctx => { const v = view(ctx); return Text(v ? "PM2.5 " + v.pm + " · " + v.temp : "PM2.5 –"); },
  },
};
