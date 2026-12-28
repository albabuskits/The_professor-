// Supabase Edge Function: complete-password-reset
//
// Completes an in-app password recovery session without asking for an MFA code. GoTrue rejects
// `PUT /auth/v1/user` with `insufficient_aal` when the account has TOTP MFA enabled, even though
// the user proved control of the recovery email. The client calls this function only after
// redeeming a recovery link; the function verifies that the bearer is a genuine GoTrue recovery
// session, then uses the server-side service-role key (never shipped in any APK) to set the new
// password through the Admin API. GoTrue's admin update clears pending tokens and signs the user
// out of all existing sessions.
//
// Request:  POST { "password": "<new password>" }
//           Authorization: Bearer <short-lived recovery access token>
// Response: 200 { "success": true }
//
// Required secrets (platform-provided in Supabase Edge Functions):
//   SUPABASE_URL
//   SUPABASE_ANON_KEY (or SUPABASE_PUBLISHABLE_KEY)
//   SUPABASE_SERVICE_ROLE_KEY (or SUPABASE_SECRET_KEY)
// The service key never leaves the function runtime and is never returned to the client.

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

function decodeJwtPayload(token: string): Record<string, unknown> | null {
  const parts = token.split(".");
  if (parts.length < 2) return null;
  try {
    const base64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const padded = base64.padEnd(Math.ceil(base64.length / 4) * 4, "=");
    const binary = atob(padded);
    const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
    return JSON.parse(new TextDecoder().decode(bytes)) as Record<string, unknown>;
  } catch (_e) {
    return null;
  }
}

/** The recovery link yields an AMR `recovery` claim; ordinary sign-in tokens are rejected. */
function isRecoverySession(token: string): boolean {
  const payload = decodeJwtPayload(token);
  if (!payload) return false;
  const amr = payload.amr;
  if (!Array.isArray(amr)) return false;
  return amr.some((entry) => {
    if (typeof entry === "string") return entry.toLowerCase() === "recovery";
    if (entry && typeof entry === "object") {
      const method = (entry as Record<string, unknown>).method;
      return typeof method === "string" && method.toLowerCase() === "recovery";
    }
    return false;
  });
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json(405, { code: "method_not_allowed", message: "Use POST" });
  }

  const supabaseUrl = (Deno.env.get("SUPABASE_URL") ?? "").replace(/\/+$/, "");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ??
    Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ??
    Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
  if (!supabaseUrl || !anonKey || !serviceKey) {
    console.error("complete-password-reset is missing Supabase runtime configuration");
    return json(500, { code: "server_misconfigured", message: "Password reset is not configured" });
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.toLowerCase().startsWith("bearer ")) {
    return json(401, { code: "session_expired", message: "A recovery session is required" });
  }
  const token = authHeader.slice(7).trim();
  if (!token) {
    return json(401, { code: "session_expired", message: "A recovery session is required" });
  }

  let password = "";
  try {
    const body = await req.json();
    password = typeof body?.password === "string" ? body.password : "";
  } catch (_e) {
    return json(400, { code: "validation_failed", message: "JSON body with password is required" });
  }
  if (password.length < 8) {
    return json(400, { code: "weak_password", message: "Choose a stronger password (at least 8 characters)." });
  }
  if (password.length > 256) {
    return json(400, { code: "validation_failed", message: "Password is too long" });
  }

  if (!isRecoverySession(token)) {
    return json(403, {
      code: "otp_expired",
      message: "The recovery link is no longer valid. Request a new email and try again.",
    });
  }

  // Validate the bearer with GoTrue before using the admin API; never trust unparsed claims.
  const userResponse = await fetch(`${supabaseUrl}/auth/v1/user`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${token}` },
  });
  if (!userResponse.ok) {
    return json(401, {
      code: "session_expired",
      message: "The recovery session is invalid or has expired. Request a new link.",
    });
  }
  let userId = "";
  try {
    const user = await userResponse.json();
    userId = typeof user?.id === "string" ? user.id : "";
  } catch (_e) {
    userId = "";
  }
  if (!userId) {
    return json(401, { code: "session_expired", message: "The recovery session is invalid or has expired" });
  }

  const adminResponse = await fetch(`${supabaseUrl}/auth/v1/admin/users/${encodeURIComponent(userId)}`, {
    method: "PUT",
    headers: {
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ password }),
  });

  if (!adminResponse.ok) {
    const raw = await adminResponse.text();
    let parsed: Record<string, unknown> | null = null;
    try {
      parsed = JSON.parse(raw) as Record<string, unknown>;
    } catch (_e) {
      parsed = null;
    }
    const code = typeof parsed?.error_code === "string"
      ? parsed.error_code
      : typeof parsed?.code === "string"
      ? parsed.code
      : "password_update_failed";
    if (code === "weak_password" || code === "validation_failed") {
      const message = typeof parsed?.msg === "string"
        ? parsed.msg
        : typeof parsed?.message === "string"
        ? parsed.message
        : "Choose a stronger password (at least 8 characters).";
      return json(400, { code, message });
    }
    console.error("complete-password-reset admin update failed", adminResponse.status, parsed ?? raw.slice(0, 300));
    return json(500, {
      code: "password_update_failed",
      message: "Could not update the password right now. Please try again.",
    });
  }

  return json(200, { success: true });
});
