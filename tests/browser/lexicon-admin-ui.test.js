// Parcours navigateur MAIRIE LEXICON : rôle dédié, MFA AAL2 et interface d'administration.
const H = require('./harness');

(async () => {
  const { open, check, stop, be } = await H.start();

  const admin = await open(12, 'aal2');
  let t = await admin.txt();
  check('Lexicon admin AAL2 : accès au portail municipal', /MAIRIE DE COMMUNE A/i.test(t));
  const nav = admin.getByRole('button', { name: 'MAIRIE LEXICON — Administration', exact: true });
  check('Lexicon admin AAL2 : entrée MAIRIE LEXICON visible', await nav.count() > 0);
  if (await nav.count()) {
    await nav.first().click();
    await admin.waitForFunction(
      () => document.querySelector('#app')?.innerText.includes('Administration du lexique'),
      null,
      { timeout: 10000 }
    );
  }
  t = await admin.txt();
  check('Lexicon admin AAL2 : écran d’administration chargé', /Administration du lexique/.test(t));
  check('Lexicon admin : affectations limitées à sa commune', /Admin Lexicon/.test(t) && /Agent Lexicon/.test(t) && !/Profil commune B/.test(t));
  check('Lexicon admin : auto-révocation protégée et révocation d’un autre rôle proposée',
    /Compte courant/.test(t) && await admin.locator('[data-lx="revoke"]').count() === 1);

  const rolesTab = admin.getByRole('button', { name: 'Rôles et permissions' });
  await rolesTab.click();
  await admin.waitForFunction(() => document.querySelector('#app')?.innerText.includes('Catalogue des rôles'));
  t = await admin.txt();
  check('Lexicon admin : catalogue des six rôles',
    ['Lecteur', 'Contributeur', 'Validateur', 'Arbitre', 'Gestionnaire', 'Administrateur'].every(x => t.includes(x)));
  check('Lexicon admin : règles de gouvernance affichées', /Deux validations humaines indépendantes/.test(t) && /dernier administrateur actif/.test(t));
  check('Lexicon admin : aucune erreur JavaScript', admin.errs.length === 0, admin.errs.join(';'));
  await admin.context().close();

  const adminAal1 = await open(12, 'aal1');
  t = await adminAal1.txt();
  check('Lexicon admin AAL1 : MFA requis, module non accessible',
    !/MAIRIE LEXICON/.test(t) && !/Administration du lexique/.test(t));
  await adminAal1.context().close();

  const mairieSansLexicon = await open(14, 'aal2');
  t = await mairieSansLexicon.txt();
  check('Admin mairie sans lex_admin : module MAIRIE LEXICON absent',
    !/MAIRIE LEXICON/.test(t) && await mairieSansLexicon.evaluate(() => S.lexAdmin === false));
  check('Admin mairie sans lex_admin : aucune erreur JavaScript',
    mairieSansLexicon.errs.length === 0, mairieSansLexicon.errs.join(';'));
  await mairieSansLexicon.context().close();

  await be.query("update test.interrupteurs set active = false where code = 'lexicon'");
  const masque = await open(12, 'aal2');
  t = await masque.txt();
  check('Interrupteur lexique désactivé : portail accessible, menu absent même avec lex_admin',
    /MAIRIE DE COMMUNE A/i.test(t) && !/MAIRIE LEXICON/.test(t) && await masque.evaluate(() => S.lexAdmin === false && S.lexEditor === false));
  await masque.context().close();

  await stop();
})().catch(e => { console.error('ERREUR TEST LEXICON', e); process.exit(2); });
