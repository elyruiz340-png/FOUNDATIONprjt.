import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const invalidCredentials = "Invalid username or PIN/password.";

Deno.serve(async (req: Request) => {
  const json = (body: Record<string, unknown>, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });

  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || !serviceRoleKey || !anonKey) {
    console.error("manager-unified-login: required Supabase configuration is missing");
    return json({ error: "Login service is temporarily unavailable." }, 500);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid login request." }, 400);
  }

  const username = typeof body.username === "string" ? body.username.trim() : "";
  const credential = typeof body.credential === "string" ? body.credential : "";
  if (
    !/^[a-zA-Z0-9._-]{1,80}$/.test(username) ||
    credential.length < 1 ||
    credential.length > 128
  ) {
    return json({ error: invalidCredentials }, 401);
  }

  const admin = createClient(url, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const authClient = createClient(url, anonKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  try {
    const { data: profiles, error: profileError } = await admin
      .from("restaurant_users")
      .select("id,user_id,restaurant_id,cashier_username,manager_auth_method,manager_email,manager_email_verified_at,manager_auth_setup_status")
      .eq("role", "staff")
      .ilike("position", "manager")
      .eq("is_active", true)
      .ilike("cashier_username", username.replace(/[\\%_]/g, "\\.ilike("cashier_username", username)"))
      .limit(2);

    if (profileError) {
      console.error("manager-unified-login: Manager profile lookup failed");
      return json({ error: "Login service is temporarily unavailable." }, 500);
    }

    if (!profiles || profiles.length !== 1) return json({ error: invalidCredentials }, 401);
    const manager = profiles[0];
    const authMethod = String(manager.manager_auth_method || "pin").toLowerCase();

    if (authMethod === "pin") {
      if (!/^\d{6}$/.test(credential)) return json({ error: invalidCredentials }, 401);

      const { data: verifiedData, error: verifyError } = await admin.rpc(
        "edmel_verify_staff_login_credentials_global",
        {
          p_username: username,
          p_pin: credential,
          p_expected_position: "manager",
        },
      );

      if (verifyError) {
        console.error("manager-unified-login: PIN verification failed");
        return json({ error: "Unable to verify login." }, 500);
      }

      const verified = Array.isArray(verifiedData) ? verifiedData[0] : verifiedData;
      if (
        !verified?.cashier_user_id ||
        !verified?.restaurant_id ||
        !verified?.restaurant_user_id ||
        !verified?.restaurant_slug
      ) {
        return json({ error: invalidCredentials }, 401);
      }

      const { data: activeSessions, error: activeSessionError } = await admin
        .from("staff_sessions")
        .select("id,last_activity_at,login_at")
        .eq("user_id", verified.cashier_user_id)
        .eq("restaurant_id", verified.restaurant_id)
        .eq("restaurant_user_id", verified.restaurant_user_id)
        .is("logout_at", null)
        .order("login_at", { ascending: false })
        .limit(1);

      if (activeSessionError) {
        console.error("manager-unified-login: active session check failed");
        return json({ error: "Unable to verify the current Manager session." }, 500);
      }

      const activeSession = activeSessions?.[0];
      if (activeSession) {
        const lastActivityAt = new Date(activeSession.last_activity_at || activeSession.login_at || 0).getTime();
        const isLocked = !Number.isFinite(lastActivityAt) || Date.now() - lastActivityAt >= 30 * 60 * 1000;
        if (isLocked) {
          return json({
            error: "This Manager screen is locked. Return to the existing session and enter the current Manager PIN to unlock it.",
            locked: true,
          }, 423);
        }
        return json({
          error: "This Manager account already has an active session. Return to its assigned screen or wait for the session to expire.",
          active_session: true,
        }, 409);
      }

      const { data: userResult, error: userError } = await admin.auth.admin.getUserById(
        verified.cashier_user_id,
      );
      const email = userResult?.user?.email;
      if (userError || !email) return json({ error: "Unable to complete login." }, 500);

      const { data: linkData, error: linkError } = await admin.auth.admin.generateLink({
        type: "magiclink",
        email,
      });
      const tokenHash = linkData?.properties?.hashed_token;
      if (linkError || !tokenHash) return json({ error: "Unable to complete login." }, 500);

      return json({
        auth_type: "pin",
        token_hash: tokenHash,
        type: "magiclink",
      });
    }

    if (authMethod !== "password") return json({ error: invalidCredentials }, 401);

    const managerEmail = String(manager.manager_email || "").trim().toLowerCase();
    if (
      manager.manager_auth_setup_status !== "active" ||
      !manager.manager_email_verified_at ||
      !managerEmail
    ) {
      return json({ error: invalidCredentials }, 401);
    }

    const { data: authUserData, error: authUserError } = await admin.auth.admin.getUserById(
      manager.user_id,
    );
    const authUser = authUserData?.user;
    const authEmail = String(authUser?.email || "").trim().toLowerCase();

    if (
      authUserError ||
      !authUser ||
      !authEmail ||
      !authUser.email_confirmed_at ||
      authEmail !== managerEmail
    ) {
      return json({ error: invalidCredentials }, 401);
    }

    const { data: signInData, error: signInError } = await authClient.auth.signInWithPassword({
      email: authEmail,
      password: credential,
    });

    if (signInError || !signInData?.session) {
      return json({ error: invalidCredentials }, 401);
    }

    return json({
      auth_type: "password",
      access_token: signInData.session.access_token,
      refresh_token: signInData.session.refresh_token,
    });
  } catch (_error) {
    console.error("manager-unified-login: request failed");
    return json({ error: "Login service is temporarily unavailable." }, 500);
  }
});
