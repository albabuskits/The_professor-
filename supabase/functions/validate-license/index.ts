// Supabase Edge Function: validate-license
//
// Returns the authoritative, server-computed licence entitlements for the
// calling user on a given business. The Flutter client only uses this to decide
// which screens/actions to show — every write is still authorised inside the
// database by app.require_permission() and RLS, so the client can never grant
// itself access by editing a local cache.
//
// Request:  POST { "tenant_id": "<uuid>" }  with header  Authorization: Bearer <user access token>
// Response: 200 { "entitlements": { ...app.license_entitlements... },
//                 "user": { "id": "...", "email": "..." },
//                 "verified_at": "..." }
//
// Required secrets (configured with `supabase secrets set`):
//   SUPABASE_URL (auto-provided by the platform)
//   SUPABASE_ANON_KEY (auto-provided by the platform)
//
// This function deliberately does NOT use the service_role key: it acts strictly
// on behalf of the authenticated caller, so RLS and the SECURITY DEFINER RPC
// enforce membership and licensing on the database side.

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": Deno.env.get("ALLOWED_ORIGIN") ?? "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json(405, { error: "METHOD_NOT_ALLOWED", message: "Use POST" });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!supabaseUrl || !supabaseAnonKey) {
    return json(500, { error: "SERVER_MISCONFIGURED", message: "Supabase environment is not configured" });
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.toLowerCase().startsWith("bearer ")) {
    return json(401, { error: "UNAUTHENTICATED", message: "Authorization: Bearer <access_token> is required" });
  }

  let tenantId: string | null = null;
  try {
    const body = await req.json();
    tenantId = typeof body?.tenant_id === "string" ? body.tenant_id.trim() : null;
  } catch (_e) {
    return json(400, { error: "INVALID_BODY", message: "JSON body with tenant_id is required" });
  }
  const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  if (!tenantId || !uuidPattern.test(tenantId)) {
    return json(400, { error: "INVALID_TENANT_ID", message: "tenant_id must be a UUID" });
  }

  // Import lazily so that an unreachable module returns a clean 500 instead of
  // crashing the isolate during boot.
  const { createClient } = await import("https://esm.sh/@supabase/supabase-js@2");
  const supabase = createClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });

  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData?.user) {
    return json(401, { error: "INVALID_TOKEN", message: "The access token is invalid or has expired" });
  }

  const { data, error } = await supabase.rpc("get_my_entitlements", { p_tenant_id: tenantId });
  if (error) {
    const message = error.message ?? "Unable to resolve entitlements";
    if (/not a member|permission/i.test(message)) {
      return json(403, { error: "FORBIDDEN", message: "You are not an active member of this business" });
    }
    if (/authentication/i.test(message)) {
      return json(401, { error: "UNAUTHENTICATED", message });
    }
    console.error("validate-license rpc failed", { code: error.code, message });
    return json(500, { error: "VALIDATION_FAILED", message: "Could not validate the licence right now" });
  }

  return json(200, {
    entitlements: data,
    user: { id: userData.user.id, email: userData.user.email ?? null },
    verified_at: new Date().toISOString(),
  });
});
