// Vercel serverless function: /api/imei
// Required environment variable: IMEICHECK_API_KEY
// This endpoint performs TAC/model identification only, not blacklist/iCloud/carrier checks.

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
    return res.status(503).json({ error: "IMEI služba ešte nie je aktivovaná." });
  }

  try {
    const url = new URL("https://alpha.imeicheck.com/api/free_with_key/modelBrandName");
    url.searchParams.set("key", key);
    url.searchParams.set("imei", imei);
    url.searchParams.set("format", "json");

    const upstream = await fetch(url, { method: "GET" });
    const data = await upstream.json().catch(() => ({}));

    if (!upstream.ok || data.status !== "succes" || !data.object) {
      return res.status(422).json({
        error: "Pre toto zariadenie sa nepodarilo nájsť údaje. Skontrolujte IMEI alebo skúste neskôr."
      });
    }

    return res.status(200).json({
      imei,
      brand: data.object.brand ?? "",
      model: data.object.model ?? "",
      name: data.object.name ?? "",
      source: "imeicheck.com",
      sourceUrl: "https://imeicheck.com/imei-tac-database-info/"
    });
  } catch {
    return res.status(502).json({ error: "Poskytovateľ IMEI služby je momentálne nedostupný." });
  }
}
