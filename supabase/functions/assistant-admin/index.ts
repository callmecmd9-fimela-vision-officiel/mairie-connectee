// Administration de l'assistant par la mairie : enregistrement sécurisé du token WhatsApp
// JWT requis (verify_jwt actif) : on identifie la commune et le rôle de l'appelant côté serveur.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { chiffrementConfigure, decryptField } from "../_shared/assistant-crypto.ts";
import { destinataire, graphBase, publishableKey, serviceKey } from "../_shared/assistant-whatsapp.ts";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const ANON = publishableKey();
const SERVICE = serviceKey();
// Les rôles autorisés vivent dans la base (table assistant_admin_roles) : source unique, via assistant_user_context()
const GRAPH = graphBase();
// Pas d'origine autorisée = pas de CORS ouvert : la fonction refuse de servir
const ORIGIN = Deno.env.get("ALLOWED_ORIGIN");

// Modèles de message (catégorie UTILITY) soumis à Meta pour les alertes de suivi.
// Textes à faire valider par la mairie ; la mention STOP doit rester. Nom versionné : un modèle refusé se recrée en _v2.
const MODELES: Record<string, { nom: string; corps: string; exemples: string[] }> = {
  STATUT_DEMANDE: {
    nom: "suivi_statut_demande_v1",
    corps: "Mairie de {{1}} : le statut de votre demande {{2}} a changé. Nouveau statut : {{3}}. Répondez STOP pour ne plus recevoir ces alertes.",
    exemples: ["Commune Exemple", "FIM-2026-000123", "En cours de traitement"]
  },
  DOCUMENT_PRET: {
    nom: "document_disponible_v1",
    corps: "Mairie de {{1}} : le document lié à votre demande {{2}} est disponible. Retrait : {{3}}. Répondez STOP pour ne plus recevoir ces alertes.",
    exemples: ["Commune Exemple", "FIM-2026-000123", "guichet état civil, 8h-16h"]
  }
};

const cors = {
  "Access-Control-Allow-Origin": ORIGIN ?? "null",
  // x-client-info : envoyé par supabase-js (functions.invoke) ; sans lui le navigateur bloque la requête après le préliminaire CORS
  "Access-Control-Allow-Headers": "authorization, content-type, apikey, x-client-info",
  Vary: "Origin",
  "Access-Control-Allow-Methods": "POST, OPTIONS"
};

const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

// Actions de l'agent : prendre en charge, répondre (fenêtre de 24 h), clore. La commune vient du profil, jamais du client.
// deno-lint-ignore no-explicit-any
async function handoffAction(admin: any, communeId: string, userId: string, payload: Record<string, any>) {
  const id = String(payload.handoff_id ?? "");
  if (!/^[0-9a-f-]{36}$/i.test(id)) return json(400, { error: "parametres_invalides" });
  const { data: h } = await admin
    .from("assistant_handoffs")
    .select("id, statut, agent_id, msisdn_chiffre, contact_hash, derniere_entree")
    .eq("id", id)
    .eq("commune_id", communeId)
    .maybeSingle();
  // Clôturer une demande déjà close réussit (double appui, rejeu réseau) ; toute autre action sur une demande close échoue
  if (h?.statut === "clos" && payload.action === "handoff_close") return json(200, { ok: true, deja_close: true });
  if (!h || h.statut === "clos") return json(404, { error: "demande_introuvable_ou_close" });
  // Clore est permis à tout agent de la commune (agent absent : la demande ne reste pas bloquée) ; prendre et répondre : l'agent en charge seulement
  if (payload.action === "handoff_close") {
    const { error } = await admin.rpc("assistant_handoff_close", { p_commune: communeId, p_id: id });
    return error ? json(500, { error: "erreur_cloture" }) : json(200, { ok: true });
  }

  if (h.agent_id && h.agent_id !== userId) return json(409, { error: "deja_pris_en_charge" });

  if (payload.action === "handoff_take") {
    const { data: pris } = await admin
      .from("assistant_handoffs")
      .update({ statut: "pris_en_charge", agent_id: userId })
      .eq("id", id)
      .eq("commune_id", communeId)
      .or(`agent_id.is.null,agent_id.eq.${userId}`)
      .select("id");
    return pris?.length ? json(200, { ok: true }) : json(409, { error: "deja_pris_en_charge" });
  }

  if (payload.action === "handoff_reply") {
    const texte = String(payload.texte ?? "").trim();
    if (!texte || texte.length > 1000) return json(400, { error: "texte_invalide" });
    // Règle Meta : réponse libre seulement dans les 24 h suivant le dernier message du citoyen (marge d'une heure)
    if (Date.now() - new Date(h.derniere_entree).getTime() > 23 * 3600_000) return json(409, { error: "fenetre_24h_expiree" });
    const { data: cfg } = await admin.from("assistant_configs").select("wa_phone_number_id").eq("commune_id", communeId).maybeSingle();
    const { data: token } = await admin.rpc("assistant_get_token", { p_commune: communeId });
    if (!cfg?.wa_phone_number_id || !token) return json(409, { error: "token_manquant" });

    let to: string;
    try {
      to = await decryptField(h.msisdn_chiffre, `${communeId}:${h.contact_hash}`);
    } catch {
      return json(500, { error: "dechiffrement_impossible" });
    }

    // Idempotence : la réponse est réservée AVANT l'envoi (identifiant fourni par l'interface pour chaque réponse composée).
    // Un double clic ou un rejeu réseau renvoie « déjà envoyé » au lieu d'écrire deux fois au citoyen.
    const rid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(String(payload.request_id ?? "")) ? String(payload.request_id) : crypto.randomUUID();
    const claim = await admin.from("assistant_handoff_messages").insert({ commune_id: communeId, handoff_id: id, direction: "out", contenu: texte, agent_id: userId, client_msg_id: rid });
    if (claim.error?.code === "23505") return json(200, { ok: true, deja_envoye: true });
    if (claim.error) return json(500, { error: "reservation_impossible" });

    const res = await fetch(`${GRAPH}/${cfg.wa_phone_number_id}/messages`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify({ messaging_product: "whatsapp", ...destinataire(to), type: "text", text: { body: texte } }),
      signal: AbortSignal.timeout(10_000)
    });
    if (!res.ok) {
      // Rien n'est parti : on libère la réservation pour que l'agent puisse réessayer avec le même identifiant
      await admin.from("assistant_handoff_messages").delete().eq("handoff_id", id).eq("client_msg_id", rid);
      return json(502, { error: res.status === 401 ? "token_invalide" : "envoi_echoue" });
    }

    // L'agent qui répond est tracé (agent_id) ; la prise en charge ne peut pas écraser celle d'un autre agent
    await admin.from("assistant_handoffs").update({ statut: "pris_en_charge", agent_id: userId }).eq("id", id).eq("commune_id", communeId).or(`agent_id.is.null,agent_id.eq.${userId}`);
    return json(200, { ok: true });
  }

  return json(400, { error: "action_inconnue" });
}

Deno.serve(async req => {
  if (!ORIGIN) return json(500, { error: "cors_non_configure" });
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  // 1. Identité de l'appelant (jamais de commune_id fourni par le client)
  const authHeader = req.headers.get("Authorization") ?? "";
  const userClient = createClient(URL_, ANON, { global: { headers: { Authorization: authHeader } } });
  const { data: u } = await userClient.auth.getUser();
  if (!u?.user) return json(401, { error: "non_authentifie" });

  const admin = createClient(URL_, SERVICE);

  let payload: Record<string, any>;
  try {
    payload = await req.json();
  } catch {
    return json(400, { error: "json_invalide" });
  }

  // Passage à un agent : droit « agent » (rôles agents + rôles admin), distinct du droit de configuration
  if (typeof payload.action === "string" && payload.action.startsWith("handoff_")) {
    const { data: actx } = await admin.rpc("assistant_agent_context", { p_user: u.user.id });
    const ag = Array.isArray(actx) ? actx[0] : actx;
    if (!ag?.commune_id) return json(403, { error: "commune_introuvable" });
    if (!ag.can_agent) return json(403, { error: "role_non_autorise" });
    return await handoffAction(admin, ag.commune_id, u.user.id, payload);
  }

  const { data: ctx } = await admin.rpc("assistant_user_context", { p_user: u.user.id });
  const profile = Array.isArray(ctx) ? ctx[0] : ctx;
  if (!profile?.commune_id) return json(403, { error: "commune_introuvable" });
  if (!profile.can_manage) return json(403, { error: "role_non_autorise" });
  const communeId: string = profile.commune_id;

  // 2. Statut : indique seulement si un token existe, jamais sa valeur
  if (payload.action === "status") {
    const { data: cfg } = await admin
      .from("assistant_configs")
      .select("actif, wa_phone_number_id, wa_waba_id, token_secret_id")
      .eq("commune_id", communeId)
      .maybeSingle();
    // Messages en échec sur 24 h : la mairie voit si des citoyens n'ont pas eu de réponse
    const since = new Date(Date.now() - 24 * 3600_000).toISOString();
    const { count: echecs } = await admin
      .from("assistant_messages")
      .select("id", { count: "exact", head: true })
      .eq("commune_id", communeId)
      .eq("statut", "echec")
      .gt("created_at", since);
    const { data: full } = await admin.from("assistant_configs").select("notifications_actives").eq("commune_id", communeId).maybeSingle();
    const { data: modeles } = await admin
      .from("assistant_modeles")
      .select("usage, statut, categorie, motif_rejet")
      .eq("commune_id", communeId);
    const compte = (table: string, filtre: (q: any) => any) =>
      filtre(admin.from(table).select("id", { count: "exact", head: true }).eq("commune_id", communeId)).then((r: any) => r.count ?? 0);
    const [abonnes, enAttente, echecsNotif] = await Promise.all([
      compte("assistant_contacts", q => q.eq("consentement", "accepte")),
      compte("assistant_notifications", q => q.eq("statut", "en_attente")),
      compte("assistant_notifications", q => q.eq("statut", "echec").gt("created_at", since))
    ]);
    return json(200, {
      configure: !!cfg,
      actif: cfg?.actif ?? false,
      phone_number_id: cfg?.wa_phone_number_id ?? null,
      token_present: !!cfg?.token_secret_id,
      echecs_24h: echecs ?? 0,
      notifications: {
        actives: full?.notifications_actives ?? false,
        chiffrement_ok: chiffrementConfigure(),
        modeles: modeles ?? [],
        abonnes,
        en_attente: enAttente,
        echecs_24h: echecsNotif
      }
    });
  }

  // 3. Enregistrement du token (+ identifiants du numéro)
  if (payload.action === "set_token") {
    const token = String(payload.token ?? "").trim();
    const phoneNumberId = String(payload.wa_phone_number_id ?? "").trim();
    const wabaId = payload.wa_waba_id ? String(payload.wa_waba_id).trim() : null;
    if (token.length < 30 || !/^\d{5,25}$/.test(phoneNumberId)) return json(400, { error: "parametres_invalides" });

    // Vérifie auprès de Meta que le token ouvre bien ce numéro avant de le stocker
    const check = await fetch(`${GRAPH}/${phoneNumberId}?fields=display_phone_number`, { headers: { Authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(10_000) });
    if (!check.ok) return json(422, { error: "token_ou_numero_refuse_par_meta" });

    const { data: autor } = await admin.from("assistant_configs").select("autorise_editeur").eq("commune_id", communeId).maybeSingle();
    if (!autor?.autorise_editeur) return json(403, { error: "non_autorise_par_editeur" });

    const { error: upErr } = await admin
      .from("assistant_configs")
      .update({ wa_phone_number_id: phoneNumberId, wa_waba_id: wabaId })
      .eq("commune_id", communeId);
    if (upErr) return json(upErr.code === "23505" ? 409 : 500, { error: upErr.code === "23505" ? "numero_deja_utilise" : "erreur_config" });

    const { error: tokErr } = await admin.rpc("assistant_set_token", { p_commune: communeId, p_token: token });
    if (tokErr) return json(500, { error: "erreur_enregistrement_token" });
    return json(200, { ok: true });
  }

  // 4. Activation / désactivation (refusée tant qu'il n'y a pas de token)
  if (payload.action === "set_actif") {
    const actif = payload.actif === true;
    const { data: cfg } = await admin.from("assistant_configs").select("token_secret_id, wa_phone_number_id").eq("commune_id", communeId).maybeSingle();
    if (actif && (!cfg?.token_secret_id || !cfg.wa_phone_number_id)) return json(409, { error: "token_manquant" });
    const { error } = await admin.from("assistant_configs").update({ actif }).eq("commune_id", communeId);
    return error ? json(500, { error: "erreur_config" }) : json(200, { ok: true, actif });
  }

  // 5. Modèles Meta : création (une seule fois par usage) puis synchronisation des statuts
  if (payload.action === "create_modeles" || payload.action === "sync_modeles") {
    const { data: cfg } = await admin.from("assistant_configs").select("wa_waba_id").eq("commune_id", communeId).maybeSingle();
    if (!cfg?.wa_waba_id) return json(409, { error: "waba_manquant" });
    const { data: token } = await admin.rpc("assistant_get_token", { p_commune: communeId });
    if (!token) return json(409, { error: "token_manquant" });
    const auth = { Authorization: `Bearer ${token}` };
    const resultats: { usage: string; ok: boolean; statut?: string; code?: string }[] = [];

    if (payload.action === "create_modeles") {
      for (const [usage, m] of Object.entries(MODELES)) {
        const { data: existant } = await admin.from("assistant_modeles").select("id").eq("commune_id", communeId).eq("usage", usage).maybeSingle();
        if (existant) {
          resultats.push({ usage, ok: true, statut: "deja_cree" });
          continue;
        }
        const res = await fetch(`${GRAPH}/${cfg.wa_waba_id}/message_templates`, {
          method: "POST",
          headers: { ...auth, "Content-Type": "application/json" },
          body: JSON.stringify({
            name: m.nom,
            language: "fr",
            category: "UTILITY",
            components: [{ type: "BODY", text: m.corps, example: { body_text: [m.exemples] } }]
          }),
          signal: AbortSignal.timeout(10_000)
        });
        if (!res.ok) {
          const e = await res.json().catch(() => ({}));
          // Idempotence : si le modèle existe déjà chez Meta (création précédente interrompue avant l'écriture en base,
          // ou double clic), on le reprend au lieu de signaler une erreur définitive
          const rec = await fetch(`${GRAPH}/${cfg.wa_waba_id}/message_templates?name=${encodeURIComponent(m.nom)}&fields=id,name,status,category&limit=5`, { headers: auth, signal: AbortSignal.timeout(10_000) }).catch(() => null);
          const t = rec?.ok ? ((await rec.json().catch(() => ({})))?.data ?? []).find((x: any) => x.name === m.nom) : null;
          if (t) {
            await admin.from("assistant_modeles").upsert({
              commune_id: communeId, usage, nom_meta: m.nom, langue: "fr",
              statut: String(t.status ?? "PENDING").slice(0, 30), categorie: t.category ? String(t.category).slice(0, 30) : null,
              meta_template_id: t.id ? String(t.id) : null, synced_at: new Date().toISOString()
            }, { onConflict: "commune_id,usage", ignoreDuplicates: true });
            resultats.push({ usage, ok: true, statut: "repris" });
            continue;
          }
          resultats.push({ usage, ok: false, code: String(e?.error?.error_subcode ?? e?.error?.code ?? res.status) });
          continue;
        }
        const j = await res.json();
        await admin.from("assistant_modeles").upsert({
          commune_id: communeId, usage, nom_meta: m.nom, langue: "fr",
          statut: String(j.status ?? "PENDING").slice(0, 30), categorie: j.category ? String(j.category).slice(0, 30) : null,
          meta_template_id: j.id ? String(j.id) : null, synced_at: new Date().toISOString()
        }, { onConflict: "commune_id,usage", ignoreDuplicates: true });
        resultats.push({ usage, ok: true, statut: j.status ?? "PENDING" });
      }
      return json(200, { resultats });
    }

    const { data: lignes } = await admin.from("assistant_modeles").select("usage, nom_meta").eq("commune_id", communeId);
    for (const l of lignes ?? []) {
      const res = await fetch(`${GRAPH}/${cfg.wa_waba_id}/message_templates?name=${encodeURIComponent(l.nom_meta)}&fields=name,status,category,rejected_reason&limit=5`, { headers: auth });
      if (!res.ok) {
        resultats.push({ usage: l.usage, ok: false, code: String(res.status) });
        continue;
      }
      const t = ((await res.json())?.data ?? []).find((x: any) => x.name === l.nom_meta);
      if (!t) {
        resultats.push({ usage: l.usage, ok: false, code: "introuvable_chez_meta" });
        continue;
      }
      await admin.from("assistant_modeles").update({
        statut: String(t.status ?? "PENDING").slice(0, 30),
        categorie: t.category ? String(t.category).slice(0, 30) : null,
        motif_rejet: t.rejected_reason && t.rejected_reason !== "NONE" ? String(t.rejected_reason).slice(0, 200) : null,
        synced_at: new Date().toISOString()
      }).eq("commune_id", communeId).eq("usage", l.usage);
      resultats.push({ usage: l.usage, ok: true, statut: t.status });
    }
    return json(200, { resultats });
  }

  // 6. Activation des alertes : exige le chiffrement configuré et le modèle principal approuvé par Meta
  if (payload.action === "set_notifications") {
    const actives = payload.actives === true;
    const { data: cfg } = await admin.from("assistant_configs").select("commune_id").eq("commune_id", communeId).maybeSingle();
    if (!cfg) return json(409, { error: "assistant_non_configure" });
    if (actives) {
      if (!chiffrementConfigure()) return json(500, { error: "chiffrement_non_configure" });
      const { data: m } = await admin.from("assistant_modeles").select("statut").eq("commune_id", communeId).eq("usage", "STATUT_DEMANDE").maybeSingle();
      if (m?.statut !== "APPROVED") return json(409, { error: "modele_non_approuve" });
    }
    const { error } = await admin.from("assistant_configs").update({ notifications_actives: actives }).eq("commune_id", communeId);
    return error ? json(500, { error: "erreur_config" }) : json(200, { ok: true, actives });
  }

  return json(400, { error: "action_inconnue" });
});
