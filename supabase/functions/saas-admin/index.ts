import { createClient } from "npm:@supabase/supabase-js@2.45.4";
const ORIGIN=Deno.env.get("ALLOWED_ORIGIN")??"",SITE=Deno.env.get("SITE_URL")??ORIGIN;
const cors={"Access-Control-Allow-Origin":ORIGIN,"Access-Control-Allow-Headers":"authorization, content-type, apikey, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Vary":"Origin"};
const J=(b:unknown,s=200)=>new Response(JSON.stringify(b),{status:s,headers:{...cors,"Content-Type":"application/json"}});
const clean=(v:unknown,max=200)=>String(v??"").trim().slice(0,max);
// Purge des données de test (préproduction) : phrase à saisir et fichiers déposés à vider (miroir de public.purger_donnees_test).
const PURGE_PHRASE="SUPPRIMER LES DONNEES DE TEST",PURGE_BUCKETS=["pieces","signalements-photos","documents-delivres","archives"];
// Sauvegarde : déclenche/consulte le workflow GitHub « db-backup.yml » (pg_dump chiffré). Jeton GitHub limité à ce dépôt (Actions : lecture/écriture), secret GITHUB_DISPATCH_TOKEN.
const GH_REPO=Deno.env.get("GITHUB_REPO")??"callmecmd9-fimela-vision-officiel/mairie-connectee",GH_TOKEN=Deno.env.get("GITHUB_DISPATCH_TOKEN")??"",GH_WF="db-backup.yml";
const gh=(path:string,init:RequestInit={})=>fetch("https://api.github.com/repos/"+GH_REPO+"/actions/workflows/"+GH_WF+path,{...init,headers:{"Authorization":"Bearer "+GH_TOKEN,"Accept":"application/vnd.github+json","X-GitHub-Api-Version":"2022-11-28","User-Agent":"mairie-connectee-saas-admin",...(init.headers??{})}});
// deno-lint-ignore no-explicit-any
const runsSauvegarde=async():Promise<any[]>=>{const r=await gh("/runs?per_page=6");if(!r.ok)throw new Error("GitHub a refusé la lecture (HTTP "+r.status+") : vérifiez le jeton GITHUB_DISPATCH_TOKEN");const d=await r.json();
 // deno-lint-ignore no-explicit-any
 return (d.workflow_runs??[]).map((x:any)=>({statut:String(x.status),resultat:x.conclusion?String(x.conclusion):null,declencheur:String(x.event),date:String(x.created_at),lien:String(x.html_url)}))};
// deno-lint-ignore no-explicit-any
async function viderBucket(admin:any,bucket:string,prefix=""):Promise<number>{
 let n=0;
 for(let i=0;i<200;i++){
  const {data,error}=await admin.storage.from(bucket).list(prefix,{limit:100});
  if(error||!data||!data.length)break;
  // deno-lint-ignore no-explicit-any
  const fichiers=data.filter((x:any)=>x.id).map((x:any)=>prefix?prefix+"/"+x.name:x.name);
  // deno-lint-ignore no-explicit-any
  const dossiers=data.filter((x:any)=>!x.id).map((x:any)=>x.name);
  for(const d of dossiers)n+=await viderBucket(admin,bucket,prefix?prefix+"/"+d:d);
  if(fichiers.length){const r=await admin.storage.from(bucket).remove(fichiers);if(r.error)break;n+=fichiers.length}
  if(!fichiers.length&&!dossiers.length)break;
 }
 return n;
}
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers:cors});
 if(!ORIGIN||req.headers.get("origin")!==ORIGIN)return J({error:"Origine refusée ou ALLOWED_ORIGIN non configuré"},403);
 if(req.method!=="POST")return J({error:"Méthode non autorisée"},405);
 const authorization=req.headers.get("Authorization")??"",url=Deno.env.get("SUPABASE_URL"),anon=Deno.env.get("SUPABASE_ANON_KEY"),service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 if(!authorization.startsWith("Bearer ")||!url||!anon||!service||!SITE)return J({error:"Configuration ou authentification invalide"},401);
 const caller=createClient(url,anon,{global:{headers:{Authorization:authorization}},auth:{persistSession:false,autoRefreshToken:false}});
 const {data:authData,error:authError}=await caller.auth.getUser();if(authError||!authData.user)return J({error:"Non authentifié"},401);
 const gate=await caller.rpc("saas_stats");if(gate.error)return J({error:"Accès plateforme refusé (compte actif et MFA AAL2 requis)"},403);
 const admin=createClient(url,service,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data:me,error:meError}=await admin.from("profiles").select("role,actif").eq("id",authData.user.id).maybeSingle();
 if(meError||me?.actif===false)return J({error:"Compte plateforme inactif"},403);
 let b:Record<string,unknown>;try{b=await req.json()}catch{return J({error:"Requête invalide"},400)}
 const redirectTo=new URL("/mairie",SITE).toString();
 try{
  if(b.action==="ping")return J({ok:true});
  if(b.action==="creer_mairie"){
   const email=clean(b.admin_email,254).toLowerCase(),nom=clean(b.admin_nom,120),communeNom=clean(b.nom,100),slug=clean(b.slug,40).toLowerCase(),plan=clean(b.plan,40);
   if(!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email))return J({error:"E-mail invalide"},400);
   if(!nom||!communeNom||!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(slug))return J({error:"Nom ou identifiant invalide"},400);
   if(!plan)return J({error:"Offre obligatoire"},400);
   const existing=await caller.rpc("saas_compte_par_email",{p_email:email});
   if(existing.error)return J({error:existing.error.message},400);
   let adminId:string,invited=false;
   if(existing.data?.id){
    if(existing.data.plateforme||!["citoyen","admin_mairie"].includes(existing.data.role)||existing.data.commune_id)return J({error:"Ce compte possède déjà un rôle ou une affectation : utilisez un autre e-mail"},409);
    adminId=String(existing.data.id);
   }else{
    const invite=await admin.auth.admin.inviteUserByEmail(email,{data:{nom,invite_pending:true},redirectTo});
    if(invite.error||!invite.data.user)return J({error:invite.error?.message??"Invitation impossible"},400);
    adminId=invite.data.user.id;invited=true;
   }
   const created=await caller.rpc("saas_creer_commune",{p_nom:communeNom,p_slug:slug,p_plan:plan,p_essai_jours:Math.max(0,Math.min(90,Number(b.essai_jours)||0)),p_admin:adminId,p_admin_nom:nom});
   if(created.error){if(invited)await admin.auth.admin.deleteUser(adminId);return J({error:created.error.message},400)}
   const inactive=await admin.from("profiles").update({actif:false}).eq("id",adminId);
   if(inactive.error){await admin.auth.admin.updateUserById(adminId,{ban_duration:"876000h"});return J({error:"Commune créée, compte bloqué par sécurité : "+inactive.error.message},500)}
   let base=SITE;while(base.endsWith("/"))base=base.slice(0,-1);
   return J({id:created.data,portail_citoyen:base+"/?c="+slug,portail_mairie:redirectTo,invitation:invited?"envoyee":"compte_existant",role_admin:"admin_mairie",compte_actif:false});
  }
  if(b.action==="reinit_mdp_admin"){
   const communeId=clean(b.commune,60),{data:commune,error:communeError}=await admin.from("communes").select("admin_principal").eq("id",communeId).single();
   if(communeError||!commune?.admin_principal)return J({error:"Administrateur principal introuvable"},404);
   const target=await admin.auth.admin.getUserById(String(commune.admin_principal));if(target.error||!target.data.user?.email)return J({error:"E-mail de l’administrateur introuvable"},404);
   const captcha=clean(b.captchaToken,4096);if(!captcha)return J({error:"Vérification anti-spam requise"},400);
   const publicAuth=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}});
   const reset=await publicAuth.auth.resetPasswordForEmail(target.data.user.email,{redirectTo,captchaToken:captcha});if(reset.error)return J({error:reset.error.message},400);
   await admin.rpc("_revoquer_sessions",{p_user:String(commune.admin_principal)});
   await admin.from("platform_audit").insert({admin_id:authData.user.id,action:"admin_mdp_reset_requested",commune_id:communeId});
   return J({ok:true,reset_email_sent:true});
  }
  if(b.action==="purge_apercu"){
   // Simulation : aucune suppression. Réservé aux administrateurs plateforme (AAL2) et à l'interrupteur « purge_donnees_test ».
   const r=await admin.rpc("purger_donnees_test",{p_admin:authData.user.id,p_execute:false});
   if(r.error)return J({error:r.error.message},r.error.code==="42501"?403:400);
   return J({...r.data,citoyens:(r.data?.citoyens??[]).length});
  }
  if(b.action==="purge_executer"){
   // Phrase exacte + mot de passe vérifié côté serveur (5 essais / 15 min) avant toute suppression.
   if(clean(b.confirmation,60)!==PURGE_PHRASE)return J({error:"Phrase de confirmation incorrecte"},400);
   const mdp=String(b.mot_de_passe??"").slice(0,200);if(!mdp)return J({error:"Mot de passe obligatoire"},400);
   const v=await admin.rpc("purge_verifier_mdp",{p_admin:authData.user.id,p_mdp:mdp});
   if(v.error)return J({error:v.error.message},v.error.code==="54000"?429:403);
   if(v.data!==true){await admin.from("platform_audit").insert({admin_id:authData.user.id,email:authData.user.email??null,action:"purge_mdp_refuse"});return J({error:"Mot de passe incorrect"},403)}
   const p=await admin.rpc("purger_donnees_test",{p_admin:authData.user.id,p_execute:true});
   if(p.error)return J({error:p.error.message},p.error.code==="42501"?403:400);
   const fichiers=[];for(const bucket of PURGE_BUCKETS)fichiers.push({bucket,supprimes:await viderBucket(admin,bucket)});
   let comptes=0,echecs=0;for(const id of (p.data?.citoyens??[])){const d=await admin.auth.admin.deleteUser(String(id));if(d.error)echecs++;else comptes++}
   return J({ok:true,total:p.data?.total??0,tables:(p.data?.tables??[]).length,fichiers,comptes_supprimes:comptes,comptes_echecs:echecs});
  }
   if(b.action==="sauvegarde_etat"){
   if(!GH_TOKEN)return J({configure:false,runs:[]});
   return J({configure:true,runs:await runsSauvegarde()});
  }
  if(b.action==="sauvegarde_lancer"){
   if(!GH_TOKEN)return J({error:"Sauvegarde manuelle non configurée (secret GITHUB_DISPATCH_TOKEN absent)"},503);
   const avant=await runsSauvegarde();
   if(avant.some(x=>x.statut==="queued"||x.statut==="in_progress"||x.statut==="waiting"))return J({error:"Une sauvegarde est déjà en cours"},409);
   const d=await gh("/dispatches",{method:"POST",body:JSON.stringify({ref:"main"})});
   if(d.status!==204)return J({error:"GitHub a refusé le lancement (HTTP "+d.status+")"},502);
   await admin.from("platform_audit").insert({admin_id:authData.user.id,email:authData.user.email??null,action:"sauvegarde_lancee"});
   return J({ok:true});
  }
 return J({error:"Action inconnue"},400);
 }catch(e){return J({error:e instanceof Error?e.message:"Erreur serveur"},500)}
});