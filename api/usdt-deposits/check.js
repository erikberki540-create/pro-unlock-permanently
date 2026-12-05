const SUPABASE_URL = process.env.SUPABASE_URL || "https://zqjrbakzgdcxskmwrkre.supabase.co";
const SUPABASE_PUBLIC_KEY = process.env.SUPABASE_ANON_KEY || "sb_publishable_0hS-u5WjcCu5vfzOQn0TyA_M4BcHaNy";
const USDT_TRC20_CONTRACT = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t";

function json(res, status, body) {
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.setHeader("Cache-Control", "no-store");
  return res.status(status).json(body);
}

function toMicroUnits(value) {
  const match = String(value ?? "").match(/^(\d+)(?:\.(\d{1,6}))?$/);
  if (!match) return null;
  return BigInt(match[1]) * 1000000n + BigInt((match[2] || "").padEnd(6, "0") || "0");
}

function fromMicroUnits(value) {
  const amount = BigInt(value);
  return (amount / 1000000n).toString() + "." + (amount % 1000000n).toString().padStart(6, "0");
}

export default async function handler(req, res) {
  if (req.method !== "POST") {
    res.setHeader("Allow", "POST");
    return json(res, 405, { error: "Method not allowed" });
  }

  const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const tronGridKey = process.env.TRONGRID_API_KEY;
  if (!serviceKey || !tronGridKey) {
    return json(res, 503, { error: "Payment verification is not configured on the server yet." });
  }

  const authorization = String(req.headers.authorization || "");
  const accessToken = authorization.startsWith("Bearer ") ? authorization.slice(7) : "";
  const depositId = String(req.body?.deposit_id || "");
  if (!accessToken || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(depositId)) {
    return json(res, 400, { error: "A valid session and deposit request are required." });
  }

  try {
    const userResponse = await fetch(SUPABASE_URL + "/auth/v1/user", {
      headers: { apikey: SUPABASE_PUBLIC_KEY, Authorization: "Bearer " + accessToken }
    });
    if (!userResponse.ok) return json(res, 401, { error: "Your session is invalid. Please sign in again." });
    const user = await userResponse.json();
    if (!user?.id) return json(res, 401, { error: "Could not verify your account." });

    const query = new URL(SUPABASE_URL + "/rest/v1/usdt_deposits");
    query.searchParams.set("select", "id,user_id,requested_usd,expected_usdt,destination_address,status,created_at,expires_at");
    query.searchParams.set("id", "eq." + depositId);
    query.searchParams.set("user_id", "eq." + user.id);
    query.searchParams.set("status", "eq.pending");
    query.searchParams.set("limit", "1");
    const depositResponse = await fetch(query, {
      headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey }
    });
    if (!depositResponse.ok) throw new Error("Could not read the deposit request.");
    const deposits = await depositResponse.json();
    const deposit = deposits?.[0];
    if (!deposit) return json(res, 404, { error: "This deposit request is not pending or does not belong to your account." });

    const now = Date.now();
    const expiresAt = Date.parse(deposit.expires_at);
    if (!Number.isFinite(expiresAt) || expiresAt <= now) {
      return json(res, 410, { error: "This deposit request has expired. Create a new request before sending funds." });
    }
    const expectedMicro = toMicroUnits(deposit.expected_usdt);
    if (expectedMicro === null) throw new Error("Invalid expected deposit amount.");

    const historyUrl = new URL("https://api.trongrid.io/v1/accounts/" + encodeURIComponent(deposit.destination_address) + "/transactions/trc20");
    historyUrl.searchParams.set("only_confirmed", "true");
    historyUrl.searchParams.set("only_to", "true");
    historyUrl.searchParams.set("limit", "200");
    historyUrl.searchParams.set("order_by", "block_timestamp,desc");
    historyUrl.searchParams.set("contract_address", USDT_TRC20_CONTRACT);
    historyUrl.searchParams.set("min_timestamp", String(Date.parse(deposit.created_at) - 60000));
    historyUrl.searchParams.set("max_timestamp", String(expiresAt));

    let fingerprint = "";
    let matched = null;
    for (let page = 0; page < 3; page++) {
      if (fingerprint) historyUrl.searchParams.set("fingerprint", fingerprint);
      const chainResponse = await fetch(historyUrl, {
        headers: { accept: "application/json", "TRON-PRO-API-KEY": tronGridKey }
      });
      if (!chainResponse.ok) throw new Error("TRON network lookup is temporarily unavailable.");
      const chainData = await chainResponse.json();
      const transfers = Array.isArray(chainData?.data) ? chainData.data : [];
      matched = transfers.find(tx => {
        if (tx.type !== "Transfer") return false;
        if (tx.token_info?.address !== USDT_TRC20_CONTRACT) return false;
        if (tx.to !== deposit.destination_address) return false;
        const timestamp = Number(tx.block_timestamp);
        if (!Number.isFinite(timestamp) || timestamp < Date.parse(deposit.created_at) || timestamp > expiresAt) return false;
        try { return BigInt(tx.value) === expectedMicro; } catch { return false; }
      }) || null;
      if (matched) break;
      fingerprint = chainData?.meta?.fingerprint || "";
      if (!fingerprint || transfers.length < 200) break;
    }

    if (!matched) {
      return json(res, 200, {
        status: "pending",
        message: "No matching confirmed USDT transfer found yet. Check again after the transfer is confirmed on TRON."
      });
    }

    const txid = String(matched.transaction_id || "");
    if (!/^[0-9a-f]{64}$/i.test(txid)) throw new Error("The chain returned an invalid transaction ID.");
    const amount = fromMicroUnits(expectedMicro);
    const creditResponse = await fetch(SUPABASE_URL + "/rest/v1/rpc/confirm_usdt_deposit", {
      method: "POST",
      headers: {
        apikey: serviceKey,
        Authorization: "Bearer " + serviceKey,
        "Content-Type": "application/json"
      },
      body: JSON.stringify({
        p_deposit_id: deposit.id,
        p_txid: txid,
        p_confirmed_amount: amount
      })
    });
    if (!creditResponse.ok) throw new Error("The confirmed transfer was found, but the account credit could not be completed. Contact support before sending again.");
    const credited = await creditResponse.json();
    if (credited !== true) {
      return json(res, 409, { error: "This transfer could not be credited (it may already have been used). Contact support with the transaction ID." });
    }

    return json(res, 200, { status: "confirmed", amount: deposit.requested_usd, txid });
  } catch (error) {
    return json(res, 502, { error: error.message || "Payment verification failed." });
  }
}
