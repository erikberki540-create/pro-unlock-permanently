
function isValidImei(value) {
  if (!/^\d{15}$/.test(value)) return false;

  let sum = 0;
  for (let i = 0; i < 15; i++) {
    let n = Number(value[i]);
    if (i % 2 === 1) {
      n *= 2;
      if (n > 9) n -= 9;
    }
    sum += n;
  }
  return sum % 10 === 0;
}

export default async function handler(req, res) {
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.setHeader("Cache-Control", "no-store");

  if (req.method !== "POST") {
    res.setHeader("Allow", "POST");
    return res.status(405).json({ error: "Method not allowed" });
  }

  const imei = String(req.body?.imei ?? "").replace(/\s+/g, "");

  if (!isValidImei(imei)) {
    return res.status(400).json({ error: "Zadajte platné 15-miestne IMEI." });
  }

  const key = process.env.IMEICHECK_API_KEY;
  if (!key) {
    return res.status(503).json({ error: "API kľúč nie je nastavený." });
  }

  try {
    const url = new URL("https://alpha.imeicheck.com/api/free_with_key/modelBrandName");
    url.searchParams.set("key", key);
    url.searchParams.set("imei", imei);
    url.searchParams.set("format", "json");

    const upstream = await fetch(url);
    const raw = await upstream.text();

    let data;
    try {
      data = JSON.parse(raw);
    } catch {
      return res.status(502).json({
        error: "IMEICheck vrátil neplatnú odpoveď."
      });
    }

    const status = String(data.status ?? "").toLowerCase();
    const object = data.object ?? data.data ?? {};

    if (!upstream.ok || !["succes", "success"].includes(status) || !object) {
      return res.status(422).json({
        error: "IMEICheck nevrátil údaje.",
        providerStatus: status || "bez stavu"
      });
    }

    return res.status(200).json({
      imei,
      brand: object.brand ?? object.brand_name ?? "",
      model: object.model ?? "",
      name: object.name ?? object.model_name ?? "",
      source: "imeicheck.com"
    });
  } catch {
    return res.status(502).json({
      error: "IMEICheck je momentálne nedostupný."
    });
  }
}
