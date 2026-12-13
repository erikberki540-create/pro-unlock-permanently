const SUPABASE_URL = process.env.SUPABASE_URL || "https://zqjrbakzgdcxskmwrkre.supabase.co";
const SUPABASE_PUBLIC_KEY = process.env.SUPABASE_ANON_KEY || "sb_publishable_0hS-u5WjcCu5vfzOQn0TyA_M4BcHaNy";

function json(res, status, body) {
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.setHeader("Cache-Control", "no-store");
  return res.status(status).json(body);
}

function validImei(value) {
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
  if (req.method !== "POST") {
    res.setHeader("Allow", "POST");
    return json(res, 405, { error: "Method not allowed" });
  }

  const authorization = String(req.headers.authorization || "");
  const accessToken = authorization.startsWith("Bearer ") ? authorization.slice(7) : "";
  if (!accessToken) return json(res, 401, { error: "Prihláste sa." });

  const identifierType = String(req.body?.identifier_type || "").toLowerCase();
  const identifier = String(req.body?.device_identifier || "").trim();
  const model = String(req.body?.device_model || "").trim().slice(0, 120);
  if (!["imei", "serial"].includes(identifierType)) {
    return json(res, 400, { error: "Typ identifikátora musí byť imei alebo serial." });
  }
  if (identifierType === "imei" && !validImei(identifier)) {
    return json(res, 400, { error: "IMEI musí byť platné 15-miestne číslo." });
  }
  if (identifierType === "serial" && !/^[A-Za-z0-9-]{5,64}$/.test(identifier)) {
    return json(res, 400, { error: "Sériové číslo má neplatný formát." });
  }
  if (req.body?.ownership_confirmed !== true) {
    return json(res, 400, { error: "Potvrďte, že ste vlastníkom zariadenia alebo máte oprávnenie ho zaregistrovať." });
  }

  try {
    const userResponse = await fetch(SUPABASE_URL + "/auth/v1/user", {
      headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
    });
    if (!userResponse.ok) return json(res, 401, { error: "Prihlásenie nie je platné." });
    const user = await userResponse.json();
    if (!user?.id) return json(res, 401, { error: "Používateľa sa nepodarilo overiť." });

    const existingParams = new URLSearchParams({
      select: "id,order_id,identifier_type,device_identifier,device_model,status,created_at",
      user_id: "eq." + user.id,
      identifier_type: "eq." + identifierType,
      device_identifier: "eq." + identifier,
      limit: "1"
    });
    const existingResponse = await fetch(SUPABASE_URL + "/rest/v1/device_registrations?" + existingParams, {
      headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
    });
    if (!existingResponse.ok) return json(res, 502, { error: "Nepodarilo sa skontrolovať existujúcu registráciu." });
    const existingRows = await existingResponse.json();
    if (existingRows?.[0]) {
      return json(res, 200, { status: "already_registered", registration: existingRows[0] });
    }

    const orderId = typeof req.body?.order_id === "string" ? req.body.order_id.trim() : "";
    if (orderId) {
      const orderParams = new URLSearchParams({
        select: "id",
        id: "eq." + orderId,
        user_id: "eq." + user.id,
        device_identifier: "eq." + identifier,
        limit: "1"
      });
      const orderResponse = await fetch(SUPABASE_URL + "/rest/v1/orders?" + orderParams, {
        headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
      });
      if (!orderResponse.ok) return json(res, 502, { error: "Nepodarilo sa overiť objednávku." });
      const matchingOrders = await orderResponse.json();
      if (!matchingOrders?.[0]) return json(res, 400, { error: "Objednávka nepatrí tomuto účtu alebo zariadeniu." });
    }

    const insertResponse = await fetch(SUPABASE_URL + "/rest/v1/device_registrations", {
      method: "POST",
      headers: {
        apikey: SUPABASE_PUBLIC_KEY,
        Authorization: "Bearer " + accessToken,
        "Content-Type": "application/json",
        Prefer: "return=representation"
      },
      body: JSON.stringify({
        user_id: user.id,
        order_id: orderId || null,
        identifier_type: identifierType,
        device_identifier: identifier,
        device_model: model || null,
        ownership_confirmed: true,
        status: "pending"
      })
    });
    const inserted = await insertResponse.json().catch(() => null);
    if (!insertResponse.ok) {
      const duplicate = /duplicate key|unique constraint/i.test(JSON.stringify(inserted));
      return json(res, duplicate ? 409 : 400, {
        error: duplicate ? "Toto zariadenie už máte zaregistrované." : "Registrácia zlyhala. Skontrolujte, či bola migrácia device-registrations.sql spustená."
      });
    }
    return json(res, 201, { status: "registered", registration: Array.isArray(inserted) ? inserted[0] : null });
  } catch {
    return json(res, 502, { error: "Databáza je momentálne nedostupná." });
  }
}
