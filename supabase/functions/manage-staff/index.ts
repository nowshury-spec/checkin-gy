// CheckIn GY: create, reset and remove staff logins.
// Only a platform admin (listed in public.platform_admins) may call this.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const ROLES = ["nurse", "doctor"];
const isUuid = (v: unknown) => typeof v === "string" && /^[0-9a-f-]{36}$/i.test(v);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { error: "Use POST" });

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: who } = await admin.auth.getUser(token);
  if (!who?.user) return reply(401, { error: "Please sign in again." });
  const { data: pa } = await admin.from("platform_admins").select("user_id").eq("user_id", who.user.id).maybeSingle();
  if (!pa) return reply(403, { error: "Only the CheckIn GY admin can manage staff." });

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return reply(400, { error: "Bad request." }); }
  const action = body.action;

  if (action === "create") {
    const email = String(body.email || "").trim().toLowerCase();
    const password = String(body.password || "");
    const full_name = String(body.full_name || "").trim().slice(0, 80);
    const role = String(body.role || "");
    const clinic_id = body.clinic_id;
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return reply(400, { error: "That email address doesn't look right." });
    if (password.length < 10) return reply(400, { error: "The password must be at least 10 characters." });
    if (full_name.length < 2) return reply(400, { error: "Add the person's name." });
    if (!ROLES.includes(role)) return reply(400, { error: "Choose nurse or doctor." });
    if (!isUuid(clinic_id)) return reply(400, { error: "Choose a clinic." });
    const { data: clinic } = await admin.from("clinics").select("id").eq("id", clinic_id).maybeSingle();
    if (!clinic) return reply(400, { error: "That clinic doesn't exist." });

    const { data: made, error: e1 } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
    if (e1 || !made?.user) {
      const msg = /already|registered|exists/i.test(e1?.message || "") ? "Someone already uses that email." : "Couldn't create the login.";
      return reply(400, { error: msg });
    }
    const { error: e2 } = await admin.from("staff").insert({ user_id: made.user.id, clinic_id, full_name, role, email });
    if (e2) { await admin.auth.admin.deleteUser(made.user.id); return reply(500, { error: "Couldn't add them to the clinic." }); }
    return reply(200, { ok: true, user_id: made.user.id });
  }

  if (action === "reset_password" || action === "remove") {
    const user_id = body.user_id;
    if (!isUuid(user_id)) return reply(400, { error: "Unknown staff member." });
    const { data: st } = await admin.from("staff").select("user_id").eq("user_id", user_id).maybeSingle();
    if (!st) return reply(404, { error: "That person isn't on the staff list." });
    if (action === "reset_password") {
      const password = String(body.password || "");
      if (password.length < 10) return reply(400, { error: "The password must be at least 10 characters." });
      const { error } = await admin.auth.admin.updateUserById(user_id as string, { password });
      return error ? reply(500, { error: "Couldn't reset the password." }) : reply(200, { ok: true });
    }
    const { error } = await admin.auth.admin.deleteUser(user_id as string);
    return error ? reply(500, { error: "Couldn't remove them." }) : reply(200, { ok: true });
  }

  return reply(400, { error: "Unknown action." });
});
