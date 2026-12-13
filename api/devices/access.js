const SUPABASE_URL = process.env.SUPABASE_URL || "https://zqjrbakzgdcxskmwrkre.supabase.co";
const SUPABASE_PUBLIC_KEY = process.env.SUPABASE_ANON_KEY || "sb_publishable_0hS-u5WjcCu5vfzOQn0TyA_M4BcHaNy";

function json(res, status, body) {
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.setHeader("Cache-Control", "no-store");
  return res.status(status).json(body);
}

export default async function handler(req, res) {
  if (req.method !== "GET") {
    res.setHeader("Allow", "GET");
    return json(res, 405, { error: "Method not allowed" });
  }

  const authorization = String(req.headers.authorization || "");
  const accessToken = authorization.startsWith("Bearer ") ? authorization.slice(7) : "";
  if (!accessToken) return json(res, 401, { error: "Prihláste sa." });

  const imei = String(req.query?.imei || "").replace(/\s+/g, "");
  const serialNumber = String(req.query?.serial_number || "").trim();
  if (!imei && !serialNumber) return json(res, 400, { error: "Zadajte IMEI alebo sériové číslo." });

  try {
    const userResponse = await fetch(SUPABASE_URL + "/auth/v1/user", {
      headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
    });
    if (!userResponse.ok) return json(res, 401, { error: "Prihlásenie nie je platné." });
    const user = await userResponse.json();
    if (!user?.id) return json(res, 401, { error: "Používateľa sa nepodarilo overiť." });

    const params = new URLSearchParams({
      select: "id,imei,serial_number,model,created_at",
      user_id: "eq." + user.id,
      limit: "1"
    });
    if (imei) params.set("imei", "eq." + imei);
    else params.set("serial_number", "ilike." + serialNumber);

    const deviceResponse = await fetch(SUPABASE_URL + "/rest/v1/registered_devices?" + params, {
      headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
    });
    if (!deviceResponse.ok) return json(res, 502, { error: "Nepodarilo sa overiť registráciu zariadenia." });
    const devices = await deviceResponse.json();
    const device = devices?.[0];
    if (!device) return json(res, 404, { status: "not_registered", authorized: false });

    const identifiers = [device.imei, device.serial_number].filter(Boolean);
    let completedOrder = null;
    for (const identifier of identifiers) {
      const orderParams = new URLSearchParams({
        select: "id,service_name,status,created_at",
        user_id: "eq." + user.id,
        device_identifier: "eq." + identifier,
        status: "eq.completed",
        limit: "1"
      });
      const orderResponse = await fetch(SUPABASE_URL + "/rest/v1/orders?" + orderParams, {
        headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
      });
      if (!orderResponse.ok) return json(res, 502, { error: "Nepodarilo sa overiť objednávku." });
      const orders = await orderResponse.json();
      if (orders?.[0]) { completedOrder = orders[0]; break; }
    }

    return json(res, 200, {
      status: completedOrder ? "authorized" : "registered",
      registered: true,
      authorized: Boolean(completedOrder),
      device,
      order: completedOrder
    });
  } catch {
    return json(res, 502, { error: "Overenie zariadenia zlyhalo." });
  }
}
