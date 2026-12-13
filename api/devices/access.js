const SUPABASE_URL = process.env.SUPABASE_URL || "https://zqjrbakzgdcxskmwrkre.supabase.co";
const SUPABASE_PUBLIC_KEY = process.env.SUPABASE_ANON_KEY || "sb_publishable_0hS-u5WjcCu5vfzOQn0TyA_M4BcHaNy";

function json(res, status, body) {
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.setHeader("Cache-Control", "no-store");
  return res.status(status).json(body);
}

function validImei(value) {
  if (!/^\\d{15}$/.test(value)) return false;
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

function validIdentifier(type, value) {
  if (type === "imei") return validImei(value);
  return type === "serial" && /^[A-Za-z0-9-]{5,64}$/.test(value);
}

export default async function handler(req, res) {
  if (req.method !== "GET") {
    res.setHeader("Allow", "GET");
    return json(res, 405, { error: "Method not allowed" });
  }

  const authorization = String(req.headers.authorization || "");
  const accessToken = authorization.startsWith("Bearer ") ? authorization.slice(7) : "";
  if (!accessToken) return json(res, 401, { error: "Prihláste sa." });

  const identifierType = String(req.query?.identifier_type || "").toLowerCase();
  const identifier = String(req.query?.device_identifier || "").trim();
  if (!["imei", "serial"].includes(identifierType) || !validIdentifier(identifierType, identifier)) {
    return json(res, 400, { error: "Zadajte platný typ a identifikátor zariadenia." });
  }

  try {
    const userResponse = await fetch(SUPABASE_URL + "/auth/v1/user", {
      headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
    });
    if (!userResponse.ok) return json(res, 401, { error: "Prihlásenie nie je platné." });
    const user = await userResponse.json();
    if (!user?.id) return json(res, 401, { error: "Používateľa sa nepodarilo overiť." });

    const params = new URLSearchParams({
      select: "id,order_id,identifier_type,device_identifier,device_model,ownership_confirmed,status,created_at",
      user_id: "eq." + user.id,
      identifier_type: "eq." + identifierType,
      device_identifier: "eq." + identifier,
      limit: "1"
    });
    const registrationResponse = await fetch(SUPABASE_URL + "/rest/v1/device_registrations?" + params, {
      headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
    });
    if (!registrationResponse.ok) return json(res, 502, { error: "Nepodarilo sa overiť registráciu." });
    const registrations = await registrationResponse.json();
    const registration = registrations?.[0];
    if (!registration) return json(res, 404, { status: "not_registered", registered: false, authorized: false });

    const orderParams = new URLSearchParams({
      select: "id,service_name,status,created_at",
      user_id: "eq." + user.id,
      device_identifier: "eq." + registration.device_identifier,
      status: "eq.completed",
      limit: "1"
    });
    const orderResponse = await fetch(SUPABASE_URL + "/rest/v1/orders?" + orderParams, {
      headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
    });
    if (!orderResponse.ok) return json(res, 502, { error: "Nepodarilo sa overiť objednávku." });
    const orders = await orderResponse.json();
    const completedOrder = orders?.[0] || null;
    const authorized = registration.ownership_confirmed === true && Boolean(completedOrder);

    return json(res, 200, {
      status: authorized ? "authorized" : registration.status,
      registered: true,
      authorized,
      registration,
      order: completedOrder
    });
  } catch {
    return json(res, 502, { error: "Overenie zariadenia zlyhalo." });
  }
}
