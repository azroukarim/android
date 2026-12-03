import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

type LicenceRow = {
  device_fingerprint: string;
  is_active: boolean;
  expires_at: string | null;
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: { "Access-Control-Allow-Origin": "*" } });
  }
  if (req.method !== "POST") {
    return new Response("no", { status: 405 });
  }

  let body: any = {};
  try {
    body = await req.json();
  } catch (_) {
    // Ignore malformed bodies: they are handled as a missing fingerprint.
  }

  let fingerprints: string[] = Array.isArray(body.device_fingerprints)
    ? body.device_fingerprints
    : body.device_fingerprint
      ? [body.device_fingerprint]
      : [];
  fingerprints = fingerprints
    .map((value) => String(value ?? "").trim())
    .filter((value) => value.length > 0);

  if (fingerprints.length === 0) {
    return Response.json({ error: "missing fingerprint" }, { status: 400 });
  }

  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SECRET_KEY")
    || Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")
    || Deno.env.get("SUPABASE_ANON_KEY");

  if (!url || !key) {
    return Response.json({ error: "server not configured" }, { status: 500 });
  }

  const db = createClient(url, key);

  // A device can legitimately have several licences: the stable derived MAC,
  // a real Ethernet/Wi-Fi MAC, and legacy ANDROID_ID rows. Fetch all matches
  // and choose one; `.maybeSingle()` fails as soon as more than one matches.
  // The lowercase/uppercase variants make the lookup tolerant to how the
  // administrator typed the identifier in the panel.
  const lookup = [
    ...new Set(
      fingerprints.flatMap((fingerprint) => [
        fingerprint,
        fingerprint.toUpperCase(),
        fingerprint.toLowerCase(),
      ]),
    ),
  ];

  const { data: rows, error } = await db
    .from("licenses")
    .select("device_fingerprint, is_active, expires_at")
    .eq("is_active", true)
    .in("device_fingerprint", lookup);

  if (error) {
    return Response.json({ error: error.message }, { status: 500 });
  }

  const now = Date.now();
  const expiry = (row: LicenceRow): number => {
    if (!row.expires_at) return Number.POSITIVE_INFINITY;
    const value = new Date(row.expires_at).getTime();
    return Number.isNaN(value) ? 0 : value;
  };
  const isValid = (row: LicenceRow): boolean => expiry(row) > now;
  const byLongest = (a: LicenceRow, b: LicenceRow): number => {
    const ax = expiry(a);
    const bx = expiry(b);
    if (ax === bx) return 0;
    return ax < bx ? 1 : -1;
  };

  const candidates: LicenceRow[] = Array.isArray(rows) ? rows : [];
  const valid = candidates.filter(isValid);

  // Prefer the first identifier sent by the app (the stable derived MAC),
  // then fall back to the licence with the longest remaining validity.
  let licence: LicenceRow | null = null;
  if (valid.length > 0) {
    const byFingerprint = new Map<string, LicenceRow>();
    for (const row of valid) {
      byFingerprint.set(String(row.device_fingerprint).toUpperCase(), row);
    }
    for (const fingerprint of fingerprints) {
      const row = byFingerprint.get(fingerprint.toUpperCase());
      if (row) {
        licence = row;
        break;
      }
    }
    if (!licence) {
      licence = valid.slice().sort(byLongest)[0];
    }
  }

  // When every matching licence is expired, report the furthest expiry so the
  // app can show the right reason instead of a generic failure.
  if (!licence && candidates.length > 0) {
    licence = candidates.slice().sort(byLongest)[0];
  }

  return Response.json({
    active: Boolean(licence) && isValid(licence),
    expires_at: licence ? licence.expires_at : null,
    server_time: new Date().toISOString(),
  }, { headers: { "Access-Control-Allow-Origin": "*" } });
});
