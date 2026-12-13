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

  const imei = String(req.body?.imei || "").replace(/\s+/g, "");
  const serialNumber = String(req.body?.serial_number || "").trim();
  const model = String(req.body?.model || "").trim().slice(0, 120);

  if (imei && !validImei(imei)) return json(res, 400, { error: "IMEI musí byť platné 15-miestne číslo." });
  if (serialNumber && !/^[A-Za-z0-9-]{6,64}$/.test(serialNumber)) {
    return json(res, 400, { error: "Sériové číslo má neplatný formát." });
  }
  if (!imei && !serialNumber) return json(res, 400, { error: "Zadajte IMEI alebo sériové číslo." });

  try {
    const userResponse = await fetch(SUPABASE_URL + "/auth/v1/user", {
      headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
    });
    if (!userResponse.ok) return json(res, 401, { error: "Prihlásenie nie je platné." });
    const user = await userResponse.json();
    if (!user?.id) return json(res, 401, { error: "Používateľa sa nepodarilo overiť." });

    const insertResponse = await fetch(SUPABASE_URL + "/rest/v1/registered_devices", {
      method: "POST",
      headers: {
        apikey: SUPABASE_PUBLIC_KEY,
        Authorization: "Bearer " + accessToken,
        "Content-Type": "application/json",
        Prefer: "return=representation"
      },
      body: JSON.stringify({
        user_id: user.id,
        imei: imei || null,
        serial_number: serialNumber || null,
        model: model || null
      })
    });
    const inserted = await insertResponse.json().catch(() => null);
    if (insertResponse.status === 409) {
      return json(res, 409, { error: "Toto zariadenie je už zaregistrované." });
    }
    if (!insertResponse.ok) {
      const duplicate = /duplicate key|unique constraint/i.test(JSON.stringify(inserted));
      return json(res, duplicate ? 409 : 400, {
        error: duplicate ? "Toto IMEI alebo sériové číslo je už zaregistrované." : "Registrácia zariadenia zlyhala. Skontrolujte, či bola SQL migrácia spustená."
      });
    }

    const device = Array.isArray(inserted) ? inserted[0] : null;
    if (device?.id) {
      await fetch(SUPABASE_URL + "/rest/v1/device_registration_events", {
        method: "POST",
        headers: {
          apikey: SUPABASE_PUBLIC_KEY,
          Authorization: "Bearer " + accessToken,
          "Content-Type": "application/json",
          Prefer: "return=minimal"
        },
        body: JSON.stringify({
          device_id: device.id,
          user_id: user.id,
          event_type: "registered",
          details: { source: "customer_portal" }
        })
      });
    }

    return json(res, 201, { status: "registered", device });
  } catch {
    return json(res, 502, { error: "Databáza je momentálne nedostupná." });
  }
}
