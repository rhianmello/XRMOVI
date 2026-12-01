import { createClient } from "npm:@supabase/supabase-js@2.58.0";

const origins = new Set(["https://xrmovi.com.br", "https://www.xrmovi.com.br",
  "https://frota.nospassa.com.br", "https://www.frota.nospassa.com.br"]);
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const hex = (bytes: Uint8Array) => Array.from(bytes, byte => byte.toString(16).padStart(2, "0")).join("");
const randomHex = () => hex(crypto.getRandomValues(new Uint8Array(32)));
async function verifier(salt: string, password: string) {
  const input = new TextEncoder().encode(`xrmovi-staff-v1:${salt}:${password}`);
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", input)));
}

function sessionId(token: string) {
  try {
    const payload = token.split(".")[1].replaceAll("-", "+").replaceAll("_", "/");
    const id = JSON.parse(atob(payload)).session_id;
    return typeof id === "string" && uuid.test(id) ? id : null;
  } catch {
    return null;
  }
}

Deno.serve(async (request: Request) => {
  const origin = request.headers.get("origin");
  const headers: Record<string, string> = { "cache-control": "no-store", "content-type": "application/json; charset=utf-8", vary: "Origin" };
  if (origin && origins.has(origin)) headers["access-control-allow-origin"] = origin;
  const reply = (status: number, body: object) => new Response(JSON.stringify(body), { status, headers });
  if (origin && !origins.has(origin)) return reply(403, { error: "Origem não autorizada." });
  if (request.method === "OPTIONS") {
    headers["access-control-allow-methods"] = "POST, OPTIONS";
    headers["access-control-allow-headers"] = "authorization, apikey, content-type, x-client-info";
    return new Response(null, { status: 204, headers });
  }
  if (request.method !== "POST") return reply(405, { error: "Método inválido." });

  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !secret) return reply(503, { error: "Gestão de funcionários indisponível." });
  const authorization = request.headers.get("authorization") || "";
  if (!authorization.startsWith("Bearer ")) return reply(401, { error: "Entre na sua conta." });
  const token = authorization.slice(7);
  const caller = createClient(url, anon, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false } });
  const service = createClient(url, secret, { auth: { persistSession: false } });

  try {
    const { data: identity, error: authenticationError } = await caller.auth.getUser(token);
    const actor = identity?.user;
    if (authenticationError || !actor || actor.is_anonymous) return reply(401, { error: "Sessão inválida." });
    let input;
    try { input = await request.json(); }
    catch { return reply(400, { error: "Requisição inválida." }); }

    if (input?.action === "enroll") {
      if (typeof input.company_id !== "string" || !uuid.test(input.company_id))
        return reply(400, { error: "Empresa inválida." });
      const { data: invite, error: inviteError } = await caller.rpc("xrmovi_staff_prepare_enrollment", {
        cid: input.company_id, p_email: input.email, p_name: input.full_name, p_job_title: input.job_title ?? null,
        p_role: input.role, p_status: input.status, p_permissions: input.permissions,
      });
      if (inviteError || typeof invite !== "string" || !uuid.test(invite))
        return reply(inviteError?.code === "42501" ? 403 : 409, { error: inviteError?.message || "Cadastro indisponível." });
      const { data: enrollment, error: detailsError } = await service.rpc("xrmovi_staff_enrollment_details", {
        p_invite: invite, p_actor: actor.id,
      });
      if (detailsError || !enrollment || enrollment.company_id !== input.company_id)
        return reply(409, { error: "O cadastro não está mais autorizado." });
      if (enrollment.existing_auth) return reply(202, { status: "acceptance_required" });

      const temporaryPassword = randomHex();
      const salt = randomHex();
      const hash = await verifier(salt, temporaryPassword);
      const expiresAt = new Date(Date.now() + 24 * 60 * 60_000).toISOString();
      const { data: created, error: createError } = await service.auth.admin.createUser({
        email: enrollment.email, password: temporaryPassword, email_confirm: true,
        user_metadata: { full_name: enrollment.full_name },
        app_metadata: { xrmovi_staff_managed_company_id: enrollment.company_id, xrmovi_staff_invite_id: invite },
      });
      if (createError || !created.user) {
        const { data: retry } = await service.rpc("xrmovi_staff_enrollment_details", { p_invite: invite, p_actor: actor.id });
        if (retry?.existing_auth) return reply(202, { status: "acceptance_required" });
        return reply(409, { error: "O cadastro ficou pendente. Consulte a equipe antes de tentar novamente." });
      }
      const { data: staff, error: finishError } = await service.rpc("xrmovi_staff_finalize_managed", {
        p_invite: invite, p_actor: actor.id, p_user: created.user.id, p_salt: salt, p_verifier: hash, p_expires: expiresAt,
      });
      if (finishError || !staff) return reply(409, { error: "Não foi possível concluir o vínculo. Consulte o suporte." });
      return reply(201, { status: "created", staff, temporary_password: temporaryPassword, expires_at: expiresAt });
    }

    if (input?.action === "rotate") {
      const id = sessionId(token);
      const password = input.password;
      if (!id || typeof password !== "string" || password.length < 8 || new TextEncoder().encode(password).length > 72
          || password !== input.confirm_password) return reply(400, { error: "Confirme a nova senha com pelo menos oito caracteres." });
      const { data: salt, error: saltError } = await service.rpc("xrmovi_staff_rotation_salt", { p_user: actor.id, p_session: id });
      if (saltError || !salt) return reply(403, { error: "Credencial temporária ou sessão inválida." });
      const { data: transition, error: beginError } = await service.rpc("xrmovi_staff_rotation_begin", {
        p_user: actor.id, p_session: id, p_candidate: await verifier(salt, password),
      });
      if (beginError || !transition) return reply(409, { error: beginError?.message || "Alteração indisponível." });
      const { error: updateError } = await service.auth.admin.updateUserById(actor.id, { password });
      if (updateError) {
        if ([400, 422].includes(updateError.status || 0)) {
          await service.rpc("xrmovi_staff_rotation_abort", { p_user: actor.id, p_transition: transition });
        }
        return reply(409, { error: "O serviço de autenticação não confirmou a alteração. Se necessário, tente entrar com a nova senha." });
      }
      const { data: finished, error: finishError } = await service.rpc("xrmovi_staff_rotation_finish", {
        p_user: actor.id, p_transition: transition,
      });
      if (finishError || finished !== true) return reply(409, { error: "Entre novamente para confirmar a alteração." });
      return reply(200, { status: "reauthenticate" });
    }

    if (input?.action === "reissue") {
      if (typeof input.company_id !== "string" || !uuid.test(input.company_id)
        || typeof input.user_id !== "string" || !uuid.test(input.user_id))
        return reply(400, { error: "Vínculo inválido." });
      const temporaryPassword = randomHex();
      const salt = randomHex();
      const expiresAt = new Date(Date.now() + 24 * 60 * 60_000).toISOString();
      const { data: ticket, error: prepareError } = await caller.rpc("xrmovi_staff_reissue_prepare", {
        cid: input.company_id, p_user: input.user_id, p_salt: salt,
        p_verifier: await verifier(salt, temporaryPassword), p_expires: expiresAt,
      });
      if (prepareError || !ticket)
        return reply(prepareError?.code === "42501" ? 403 : 409, { error: prepareError?.message || "Recuperação indisponível." });
      const { error: updateError } = await service.auth.admin.updateUserById(input.user_id, { password: temporaryPassword });
      if (updateError) return reply(409, { error: "A recuperação ficou pendente. Confira o vínculo antes de tentar novamente." });
      const { data: finished, error: finishError } = await service.rpc("xrmovi_staff_reissue_finish", {
        cid: input.company_id, p_user: input.user_id, p_actor: actor.id, p_ticket: ticket,
      });
      if (finishError || finished !== true) return reply(409, { error: "O serviço não confirmou a recuperação." });
      return reply(200, { status: "reissued", temporary_password: temporaryPassword, expires_at: expiresAt });
    }

    return reply(400, { error: "Ação inválida." });
  } catch {
    return reply(502, { error: "Não foi possível concluir a operação de acesso." });
  }
});
