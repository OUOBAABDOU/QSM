"""Génère le cahier des charges PDF QSM. Dépendance : reportlab."""
from pathlib import Path
from xml.sax.saxutils import escape
from reportlab.pdfgen import canvas
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.enums import TA_LEFT
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import Paragraph

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "output" / "pdf" / "Cahier_des_charges_QSM_par_sprints.pdf"
for name, file in [("Arial", "arial.ttf"), ("ArialB", "arialbd.ttf")]:
    pdfmetrics.registerFont(TTFont(name, str(Path("C:/Windows/Fonts") / file)))

W, H = A4
INK = colors.HexColor("#172C40")
TEAL = colors.HexColor("#087F8C")
MUTED = colors.HexColor("#52677A")
LIGHT = colors.HexColor("#EAF3F4")
LINE = colors.HexColor("#D4DFE5")
WHITE = colors.white
styles = {
    "body": ParagraphStyle("body", fontName="Arial", fontSize=10.5, leading=15, textColor=INK),
    "small": ParagraphStyle("small", fontName="Arial", fontSize=9, leading=13, textColor=MUTED),
    "head": ParagraphStyle("head", fontName="ArialB", fontSize=12, leading=16, textColor=TEAL),
    "title": ParagraphStyle("title", fontName="ArialB", fontSize=23, leading=28, textColor=INK),
}

SPRINTS = [
("Cadrage et état des lieux", "Établir une base de réception reproductible.", [
 "Recenser les écrans Flutter, les tables SQLite, les routes FastAPI, les migrations et les tests existants.",
 "Comparer les parcours à USMS V2.1. Pour chaque exigence, consigner état, preuve, écart, responsable et priorité.",
 "Choisir le commerce pilote, les appareils, la devise et les unités. Préparer des données fictives et les fichiers CSV/Excel de recette.",
 "Recenser les besoins par activité. Valider les profils à livrer et les options sectorielles à reporter."
], "Un responsable retrouve la version testée et la preuve de chaque exigence. Les écarts non vérifiés restent ouverts.",
 "Matrice de couverture, versions identifiées, jeu de données et plan de recette.",
 "Dépendance : accès au dépôt et aux références USMS. Décision de sortie : valider les parcours de la bêta."),
("Configuration, accès et catalogue", "Préparer le commerce et ses articles.", [
 "Au premier démarrage, saisir le nom, la devise et la langue. Choisir un profil métier ou « Autre activité ». Proposer des catégories et unités modifiables.",
 "Créer, rechercher, modifier et archiver un produit. Définir référence, catégorie, unité, prix, coût et seuil ; renseigner le code-barres si disponible.",
 "Configurer les rôles propriétaire, vendeur et responsable stock. Vérifier les permissions sur les actions et la préférence d’interface.",
 "Prévisualiser les changements de profil et conserver les données existantes. La visibilité des modules ne modifie pas les droits."
], "Le profil persiste au redémarrage. Une référence en double est refusée. Un vendeur sans droit ne modifie pas les paramètres protégés.",
 "Écrans de démarrage et catalogue, contrôles de droits, tests de persistance.",
 "Dépendance : sprint 0. Les modes simple et avancé utilisent les mêmes données."),
("Stock, import et inventaire", "Obtenir un stock physique fiable et traçable.", [
 "Prévisualiser les imports produits, contacts et stock initial. Signaler la ligne invalide et permettre la correction avant validation.",
 "Enregistrer entrées et sorties avec motif, date, opérateur et référence. Afficher disponible, seuil et historique.",
 "Configurer unités, conversions et seuils par produit. Convertir carton et pièce dans l’unité de stock. Refuser les sorties dépassant le disponible en mode simple.",
 "Compter le stock, comparer au théorique et faire approuver l’ajustement. Signaler les mouvements survenus pendant le comptage."
], "Deux cartons de 20 ajoutent 40 pièces. Un comptage de 8 sur un théorique de 10 produit un mouvement de −2 après approbation.",
 "Import contrôlé, registre des mouvements, fiche d’inventaire et tests d’écart.",
 "Dépendance : catalogue et unités du sprint 1. Les corrections conservent l’historique."),
("Achats et réceptions", "Suivre les quantités commandées et réellement reçues.", [
 "Créer une fiche fournisseur et une commande avec lignes, quantités, unités et prix d’achat. Adapter les conditionnements aux besoins du profil.",
 "Réceptionner une commande totalement ou partiellement. Conserver le reste à recevoir et le lien avec la commande.",
 "Créer les mouvements de stock à la validation. Empêcher la répétition d’une réception et tracer les corrections."
], "Sur 40 pièces commandées, 25 reçues ajoutent 25 au stock et laissent 15 à recevoir. Relancer la validation ne crée aucun mouvement supplémentaire.",
 "Fiches fournisseurs, commandes et réceptions, tests de réception partielle et de doublon.",
 "Dépendance : mouvements et conversions du sprint 2."),
("Vente et crédit", "Vendre rapidement avec un total et un stock cohérents.", [
 "Rechercher ou scanner les articles, modifier les quantités autorisées et afficher le total du panier. Prévoir les tarifs autorisés pour le profil.",
 "Valider la vente avec une référence unique. Enregistrer les prix et coûts historiques et diminuer le stock une seule fois.",
 "Pour une vente à crédit, exiger un client. Afficher le reste à payer et enregistrer les règlements ultérieurs à leur date."
], "Une vente de 3 pièces retire 3 pièces. Pour un crédit de 100 réglé à hauteur de 40, le solde est 60 et un seul encaissement de 40 apparaît.",
 "Écran de vente, fiche client et échéancier des règlements, tests de validation.",
 "Dépendance : stock disponible et règles de prix validés. La vente et ses mouvements sont atomiques."),
("Caisse, retours et documents", "Justifier les flux et clôturer la session de caisse.", [
 "Ouvrir une session avec fonds initial. Enregistrer encaissements, remboursements et dépenses avec leur mode de paiement.",
 "Lier un retour à la vente et à la ligne d’origine. Contrôler la quantité encore retournable et l’état de remise en stock.",
 "Comparer espèces attendues et comptées à la clôture. Générer reçu et facture PDF avec numéro, date, identité et montants. Configurer les coordonnées du commerce.",
 "Tester l’enregistrement et le partage des documents selon la plateforme."
], "Un retour de 1 sur 3 laisse 2 retournables. Avec 100 en fonds, 30 encaissés et 10 remboursés en espèces, le théorique est 120.",
 "Session et rapport de clôture, retour traçable, modèles PDF et tests de calcul.",
 "Dépendance : ventes et règlements du sprint 4. Les paiements non espèces restent séparés du tiroir."),
("Réception de la bêta locale", "Livrer une candidate utilisable par les pilotes.", [
 "Afficher ventes, encaissements, remboursements, dépenses et alertes du jour avec des libellés distincts. Tester le profil quincaillerie et un second profil sur données fictives.",
 "Créer une sauvegarde chiffrée et restaurer une copie de test sur un autre poste compatible. Vérifier produits et opérations.",
 "Exécuter R01 à R13 sur chaque plateforme annoncée, relancer les suites automatisées et corriger les blocages.",
 "Préparer versions identifiées, guide de démarrage, limites connues et fiche de retour."
], "Tous les scénarios applicables réussissent. Aucun écart inexpliqué de stock ou de caisse ne subsiste. Le responsable consigne sa décision.",
 "Candidate Android/Windows selon recette, rapport de tests, procédure de restauration.",
 "Dépendance : parcours locaux validés. Les tests automatiques ne remplacent pas les essais matériels."),
("Pilote terrain et stabilisation", "Confirmer l’usage réel dans deux à trois quincailleries.", [
 "Prévoir deux semaines d’essai. Définir avec chaque commerce quel système fait foi pendant le pilote.",
 "Observer vente, encaissement, retour et sauvegarde en autonomie. Consigner les difficultés avec version et plateforme.",
 "Classer les retours en blocages, erreurs de calcul, difficultés d’usage et demandes. Corriger puis rejouer les scénarios concernés."
], "Un commerçant réalise les parcours sans assistance permanente. Les incidents bloquants sont résolus ou le déploiement est suspendu.",
 "Bilan du pilote, registre d’incidents, preuves de nouvel essai et décision de poursuite.",
 "Dépendance : réception de la bêta. Éviter les données personnelles inutiles dans les rapports."),
("Version commerciale locale", "Préparer une distribution stable et récupérable.", [
 "Consolider les avoirs, l’immutabilité des pièces validées et les conversions d’unités.",
 "Vérifier les mentions commerciales et obligations locales avec un professionnel compétent pour le pays ciblé.",
 "Préparer installateurs, signature selon plateforme, mises à jour et procédure de retour arrière. Tester les migrations sur copies.",
 "Vérifier le journal d’audit et les accès. Documenter installation, récupération et limites."
], "Installation et mise à jour réussissent sur les plateformes annoncées. Les historiques restent consultables et aucun défaut bloquant n’est ouvert.",
 "Version stable identifiée, guide d’installation, rapport de migration et validation commerciale.",
 "Dépendance : bilan du pilote et validation des règles locales."),
("Pilote connecté et synchronisation", "Valider les échanges entre deux appareils avant activation.", [
 "Versionner les contrats API FastAPI et vérifier les droits côté serveur. Tester les migrations PostgreSQL sur une base isolée.",
 "Identifier chaque opération, reprendre après coupure et détecter les doublons. Définir le traitement des conflits.",
 "Tester ventes concurrentes, quotas et politique de vente hors ligne. Préparer supervision, sauvegarde et restauration serveur."
], "Deux appareils reprennent après coupure sans duplication. Les conflits sont visibles et traitables. La politique de concurrence est approuvée.",
 "Rapport de synchronisation, contrats API, procédure de reprise et test de restauration.",
 "Dépendance : socle local stable. L’activation multisite exige une recette dédiée."),
("Multi-sites et traçabilité", "Gérer plusieurs dépôts si le besoin est confirmé.", [
 "Définir dépôts, emplacements et droits par site. Afficher stocks physiques, réservés et disponibles.",
 "Créer des transferts avec départ, transit et réception. Gérer les écarts et les autorisations.",
 "Ajouter lots, séries, péremption et quarantaine pour les articles concernés. Définir les règles de sortie et de contrôle."
], "Un transfert conserve la quantité totale et distingue transit et réception. Un lot est retrouvé depuis son entrée jusqu’à sa sortie.",
 "Registre de transferts, suivi des lots et tests de droits par site.",
 "Conditionnel : confirmer le nombre de sites et les exigences de traçabilité avant engagement."),
("Analyse et intégrations", "Enrichir les décisions commerciales sur des données vérifiées.", [
 "Consolider valorisation et marge avec coûts historisés, retours datés et signalement des coûts manquants.",
 "Prioriser tarifs avancés, rapports consolidés et exports selon les usages observés.",
 "Étudier les interfaces de paiement et de comptabilité. Définir contrats, règles locales, contrôle des accès et recette propre à chaque intégration."
], "Les rapports concordent avec un jeu chiffré connu. Un coût manquant est signalé. Un export est refusé sans permission.",
 "Rapports rapprochés, jeux de calcul, spécifications d’intégration et tests.",
 "Conditionnel : les intégrations externes sont engagées après validation des besoins et contrats."),
("Extensions sectorielles", "Arbitrer les extensions selon leur valeur et leur coût.", [
 "Étudier production et nomenclatures, logistique avancée, comptabilité, maintenance ou projets comme lots distincts.",
 "Évaluer Web, iOS et automatisation avec leurs contraintes de sécurité, de budget et de maintenance.",
 "Pour chaque lot retenu, définir acteurs, données, règles, dépendances et critères chiffrés. Planifier ensuite les sprints nécessaires."
], "Chaque extension retenue possède un périmètre approuvé et une recette mesurable. Les extensions non retenues restent hors livraison.",
 "Dossier d’arbitrage et cahier des charges du lot choisi.",
 "Conditionnel : ce sprint sert au cadrage des extensions. Leur réalisation demande une planification spécifique.")
]

CHECKS = [
 ["Comparer la liste des écrans au code et aux routes. Marquer chaque exigence comme vérifiée, partielle ou à vérifier.",
  "Faire valider le périmètre du pilote et enregistrer les exclusions avant de sélectionner les tâches."],
 ["Créer un produit sans référence puis avec une référence déjà utilisée. Vérifier les messages et l’absence de doublon.",
  "Changer de mode d’interface puis revenir au mode initial. Vérifier que les données et permissions restent identiques.",
  "Choisir « Autre activité », modifier les catégories puis changer de profil. Vérifier la conservation des produits et des droits."],
 ["Importer un fichier invalide sans valider de lignes. Corriger puis vérifier les quantités et l’historique.",
  "Tester un ajustement sans permission et une sortie supérieure au disponible. Les deux opérations sont refusées.",
  "Pendant un comptage, enregistrer un mouvement sur l’article. Vérifier le signalement avant approbation."],
 ["Réceptionner 25 puis 15 pièces sur 40. Vérifier les statuts partiel puis terminé.",
  "Tenter de réceptionner 41 pièces sur 40. Vérifier le refus ou le traitement explicite de l’écart selon la règle approuvée."],
 ["Tenter un crédit sans client et une vente sans stock suffisant. Vérifier les refus.",
  "Changer le prix du catalogue après la vente. Vérifier que le montant de la vente historique reste inchangé."],
 ["Retourner un article non revendable. Vérifier que le remboursement ne crée pas une remise en stock automatique.",
  "Clôturer avec un écart de −2 et vérifier sa trace. Contrôler qu’un paiement électronique ne modifie pas les espèces."],
 ["Comparer les totaux de la journée aux pièces de test. Vérifier le partage Android ou l’enregistrement PDF selon la plateforme.",
  "Restaurer une sauvegarde sur une installation de test distincte et comparer stock, ventes, dettes et caisse."],
 ["Observer un vendeur réaliser une vente et un retour. Noter les étapes qui nécessitent une aide.",
  "Pour chaque correction, conserver la version et la preuve du nouvel essai. Décider de la suite du pilote."],
 ["Mettre à jour une copie de la base d’une version précédente. Comparer les historiques et les soldes.",
  "Vérifier l’installation sur un poste propre et documenter la récupération en cas d’échec de mise à jour."],
 ["Renvoyer deux fois le même identifiant d’opération. Vérifier qu’une seule opération est enregistrée.",
  "Faire vendre le dernier article sur deux appareils hors ligne. Comparer le résultat à la politique approuvée et vérifier le traitement du conflit."],
 ["Expédier 10 pièces du dépôt A vers B. Vérifier le transit avant réception et les quantités après réception.",
  "Tenter une opération sur un site interdit. Pour un lot suivi, retrouver sa provenance et sa destination."],
 ["Calculer la marge sur un jeu dont les coûts et retours sont connus. Vérifier le rapport ligne par ligne.",
  "Retirer le coût d’une ancienne ligne de test. Vérifier que le rapport signale le calcul incomplet."],
 ["Pour le lot retenu, identifier les utilisateurs, données, règles et dépendances techniques.",
  "Évaluer le coût et les risques, puis consigner la décision et les critères de réception du lot."]
]

def para(c, text, x, y, width, style="body"):
    p = Paragraph(escape(text), styles[style])
    _, h = p.wrap(width, H)
    p.drawOn(c, x, y-h)
    return y-h

def base(c, page, section):
    c.setFillColor(TEAL); c.rect(0, H-8, W, 8, fill=1, stroke=0)
    c.setFont("ArialB", 9); c.setFillColor(TEAL); c.drawString(46, H-34, "QSM  /  CAHIER DES CHARGES")
    c.setFont("Arial", 9); c.setFillColor(MUTED); c.drawRightString(W-46, H-34, section)
    c.setStrokeColor(LINE); c.line(46, 42, W-46, 42)
    c.setFont("Arial", 8); c.drawString(46, 27, "Quincaillerie Stock Manager  |  Version de travail")
    c.drawRightString(W-46, 27, f"{page:02d}")

def section(c, y, title, items):
    y = para(c, title, 46, y, W-92, "head") - 6
    for item in items:
        c.setFillColor(TEAL); c.circle(50, y-6, 2, fill=1, stroke=0)
        y = para(c, item, 61, y, W-107) - 5
    return y-11

def block(c, y, title, text):
    y = para(c, title, 46, y, W-92, "head")-4
    return para(c, text, 46, y, W-92)-16

def sprint_page(c, i, data):
    title, objective, tasks, test, deliver, dep = data
    base(c, i+5, "Fiches de sprint")
    y = H-68
    label = "Bêta locale" if i <= 6 else "Stabilisation et pilote connecté" if i <= 9 else "Conditionnel"
    y = para(c, f"SPRINT {i:02d}  /  {label}", 46, y, W-92, "head")-9
    y = para(c, title, 46, y, W-92, "title")-16
    y = block(c, y, "Objectif", objective)
    y = section(c, y, "Travaux et exigences", tasks)
    y = section(c, y, "Contrôles complémentaires", CHECKS[i])
    y = block(c, y, "Critère d’acceptation", test)
    y = block(c, y, "Livrables", deliver)
    y = block(c, y, "Dépendances et décisions", dep)
    if y < 52: raise ValueError(f"Page sprint {i} trop longue : {y}")
    c.showPage()

def general(c, page, title, groups):
    base(c, page, "Référentiel")
    y = para(c, title, 46, H-69, W-92, "title")-22
    for heading, items in groups:
        y = section(c, y, heading, items)
    if y < 52: raise ValueError(f"Page {page} trop longue : {y}")
    c.showPage()

def main():
    OUT.parent.mkdir(parents=True, exist_ok=True)
    c = canvas.Canvas(str(OUT), pagesize=A4)
    c.setTitle("QSM - Cahier des charges par sprints")
    c.setAuthor("Projet QSM")
    base(c, 1, "Édition de travail")
    c.setFillColor(INK); c.rect(0, H-355, W, 265, fill=1, stroke=0)
    c.setFillColor(WHITE); c.setFont("ArialB", 38); c.drawString(46, H-162, "QSM")
    c.setFont("ArialB", 23); c.drawString(46, H-207, "Cahier des charges")
    c.setFont("Arial", 19); c.drawString(46, H-239, "Gestion de stock par sprints")
    c.setFont("Arial", 11); c.drawString(46, H-282, "Quincaillerie Stock Manager")
    y = para(c, "Guide de réalisation, de validation et de livraison", 46, H-388, W-92, "title")-18
    para(c, "13 sprints proposés • Android et Windows • Fonctionnement local et pilote connecté", 46, y, W-92)
    para(c, "Document de travail adapté au projet existant. Les critères de réception doivent être vérifiés sur les versions effectivement livrées.", 46, y-56, W-92, "small")
    c.showPage()
    general(c, 2, "Mode d’emploi et calendrier", [
      ("Périmètre retenu", ["Une quincaillerie, une boutique et un poste principal pour la bêta locale. Les versions Android et Windows sont réceptionnées séparément.",
       "Le socle comprend catalogue, stock, achats, ventes, crédit, caisse et documents. Les fonctions avancées sont activées selon les besoins et les droits."]),
      ("Lire les sprints", ["Chaque fiche présente un objectif, les travaux, un critère d’acceptation, les livrables et les dépendances. Vérifier d’abord les fonctions déjà présentes dans le dépôt.",
       "Hypothèse de planification : deux semaines par sprint. Le calendrier dépend de l’équipe et des écarts constatés. Les sprints 10 à 12 sont conditionnels.",
       "Sprints 0 à 6 : bêta locale. Sprint 7 : pilote terrain. Sprint 8 : stable locale. Sprint 9 : pilote connecté. Sprints 10 à 12 : extensions."]),
      ("Repères de lecture", ["Pages 3 et 4 : règles métier et acteurs. Pages 5 à 17 : fiches des sprints 0 à 12. Pages 18 à 21 : écrans, données, recette et exploitation. Pages 22 à 26 : annexes pratiques.",
       "Le profil métier propose des paramètres modifiables. Il ne confère aucun droit. Voir les exemples en page 26.",
       "Le cahier USMS V2.1 et son avenant restent les références indiquées par le projet. Ce document propose un ordre de réalisation."])])
    general(c, 3, "Règles de gestion", [
      ("Stock et traçabilité", ["RG01 — Référence unique par commerce. L’archivage conserve les liens historiques.",
       "RG02 — Toute variation crée un mouvement daté, référencé et attribué. Une correction crée un mouvement compensatoire.",
       "RG03 — Réception et vente modifient le stock une seule fois. Les quantités sont converties dans l’unité de stock.",
       "RG04 — Disponible = physique moins réservé lorsque les réservations sont actives. En mode simple, refuser une sortie supérieure au disponible."]),
      ("Vente, crédit et caisse", ["RG05 — Une vente à crédit exige un client. Un règlement réduit la dette et crée un encaissement à sa date.",
       "RG06 — Un retour référence la vente et respecte le reste retournable. Enregistrer séparément remboursement et remise en stock.",
       "RG07 — Espèces théoriques = fonds initial + entrées espèces − sorties espèces. Distinguer ventes et encaissements.",
       "RG08 — Conserver prix et coûts historiques. Documenter précision décimale et arrondis."])])
    general(c, 4, "Acteurs et contrôles", [
      ("Rôles", ["Propriétaire : paramètres, utilisateurs, résultats, corrections autorisées et sauvegardes.",
       "Vendeur : recherche, vente, encaissement et remise des justificatifs selon ses droits.",
       "Responsable stock : réceptions, comptages et proposition d’ajustements.",
       "Responsable de réception : vérifie les preuves et consigne la décision de mise en service."]),
      ("Contrôles techniques", ["RG09 — Les permissions sont vérifiées au moment de l’action et côté serveur pour les opérations connectées.",
       "RG10 — Les opérations liées de vente, stock et paiement sont atomiques dans leur base. Une nouvelle tentative ne doit pas dupliquer la pièce.",
       "RG11 — Les sauvegardes sont chiffrées. Conserver la phrase secrète séparément et vérifier la restauration sur une copie."]),
      ("Socle du projet", ["Flutter pour Android et Windows, SQLite local et migrations versionnées. Pilote serveur FastAPI, SQLAlchemy, Alembic et PostgreSQL.",
       "La décision de conserver FastAPI est documentée dans le dépôt. La validation formelle du responsable reste à consigner."])])
    for i, data in enumerate(SPRINTS): sprint_page(c, i, data)
    general(c, 18, "Écrans et parcours", [
      ("Parcours quotidien", ["Accueil : accès à Vendre, Ajouter un produit, Approvisionner et Voir ma journée. Afficher les alertes selon les droits.",
       "Catalogue : recherche, filtres, fiche, unités, prix, seuil et archivage. Stock : disponible, mouvements et inventaires.",
       "Achats : fournisseurs, commandes, réceptions et reste à recevoir. Vente : panier, client, paiement et justificatif.",
       "Caisse : ouverture, mouvements espèces et clôture. Clients : historique, dette et règlements. Rapports : synthèse du jour et exports autorisés."]),
      ("Paramètres et cas d’erreur", ["Paramètres : profil, rôles, préférence de mode, sauvegarde et restauration.",
       "Afficher un message compréhensible si la quantité est insuffisante, si un import est invalide ou si une action est interdite.",
       "Après une interruption, permettre de vérifier si l’opération a été validée avant une nouvelle tentative."])])
    general(c, 19, "Données et qualité", [
      ("Entités principales", ["Commerce, utilisateur et rôle : paramètres, identité, permissions et préférence d’interface.",
       "Produit, catégorie et unité : référence, code-barres, prix, coût, seuil et conversion. Stock et mouvement : produit, emplacement, quantité, date, motif et opérateur.",
       "Fournisseur, achat et réception : lignes et quantités. Client, vente et ligne : références, quantités, prix et coûts historisés.",
       "Paiement, caisse, dépense et retour : montants, dates, modes et pièces liées. Inventaire : théorique, comptage, écart et validation.",
       "Journal d’audit : acteur, action, objet, date et référence. Préserver intégrité et historique lors des migrations."]),
      ("Exigences non fonctionnelles", ["Mesurer recherche et validation sur un catalogue représentatif. Fixer les seuils de performance au cadrage selon les appareils.",
       "Tester persistance, reprise, permissions et migrations. Protéger les secrets et limiter les données exportées.",
       "Vérifier lisibilité des PDF, libellés français et parcours sur chaque plateforme annoncée."])])
    general(c, 20, "Plan de recette", [
      ("Scénarios de la bêta", ["R01 installation et profil ; R02 import de 100 produits avec une ligne invalide ; R03 stock initial conforme.",
       "R04 réception de 2 cartons de 20 ; R05 vente de 3 pièces au comptant ; R06 crédit de 100 et règlement de 40.",
       "R07 retour d’une pièce ; R08 clôture et écart de caisse ; R09 reçu et facture PDF lisibles.",
       "R10 synthèse du jour ; R11 sauvegarde et restauration sur copie ; R12 redémarrage ; R13 vente autonome par un commerçant.",
       "Ajouter inventaire avec écart, double validation, permissions et mouvements pendant comptage. Pour le connecté, tester coupures et concurrence sur deux appareils."]),
      ("Fiche de preuve", ["Pour chaque scénario, noter version, appareil, date, opérateur, données de départ, résultat attendu, résultat constaté et preuve.",
       "Bloquer la livraison en cas de blocage ou d’écart inexpliqué de stock ou de caisse. Documenter les tests non applicables et les limites connues."])])
    general(c, 21, "Livraison et décisions", [
      ("Définition de terminé", ["Exigences démontrées sur données de test, tests pertinents réussis, historique préservé et documentation actualisée.",
       "Livrer versions identifiées, sources et migrations, guide utilisateur, rapport de recette, procédure de sauvegarde/restauration et limites connues.",
       "P0 bloque la livraison. P1 couvre les parcours annoncés avant diffusion aux pilotes. Arbitrer les extensions après retour terrain."]),
      ("Décisions à consigner", ["Confirmer plateforme principale, devise, unités, crédit, volumes, pays de déploiement et responsable de réception.",
       "À chaque sprint, démontrer les parcours, consigner les écarts et décider de poursuivre, corriger ou reporter.",
       "Avant commercialisation, faire valider les obligations locales par un professionnel compétent. La validation du pilote ne vaut pas certification réglementaire."]),
      ("Références du dépôt", ["docs/CAHIER_DES_CHARGES_QSM_PAR_SPRINT.md ; docs/CAHIER_DES_CHARGES_BETA_COMMERCE.md ; docs/FEUILLE_DE_ROUTE_QSM.md.",
       "docs/USMS_V2_1_ADAPTATION.md ; docs/DECISION_ARCHITECTURE_API.md ; docs/recette_beta/RECETTE_DEMARRAGE.md."])])
    general(c, 22, "Recette détaillée : stock", [
      ("T01 — Import contrôlé", ["Préparer 100 produits fictifs dont une référence en double. Ouvrir l’aperçu d’import. Vérifier que la ligne et le motif sont indiqués.",
       "Corriger le fichier et relancer. Valider une fois. Attendu : 100 produits uniques, quantités conformes au fichier et aucune insertion lors du premier aperçu."]),
      ("T02 — Réception et conversion", ["Créer une commande de 40 pièces. Réceptionner 2 cartons de 20. Vérifier stock initial + 40 et reste à recevoir nul.",
       "Relancer la même validation. Attendu : une seule réception et un seul ensemble de mouvements liés."]),
      ("T03 — Inventaire", ["Avec un théorique de 10, saisir un comptage de 8. Faire approuver l’écart de −2 par un utilisateur autorisé.",
       "Contrôler l’historique et le disponible final de 8. Si un mouvement intervient pendant le comptage, vérifier que l’écart est signalé avant validation."])])
    general(c, 23, "Recette détaillée : comptoir", [
      ("T04 — Vente et crédit", ["Préparer 10 pièces. Vendre 3 pièces au comptant. Attendu : 7 pièces et encaissement égal au total payé.",
       "Créer une vente à crédit de 100 pour un client, puis enregistrer 40. Attendu : dette de 60, encaissement de 40 et une seule vente de 100."]),
      ("T05 — Retour", ["Depuis une vente de 3 pièces, retourner 1 pièce en indiquant si elle est remise en stock. Vérifier le document et le remboursement effectif.",
       "Essayer de retourner plus que les 2 pièces restantes. Attendu : refus avec message compréhensible."]),
      ("T06 — Clôture", ["Ouvrir avec 100 en espèces, encaisser 30 et rembourser 10 en espèces. Compter 118. Attendu : théorique 120, écart compté moins théorique de −2.",
       "Produire le PDF de la vente et du reçu. Vérifier numéro, date, identité, lignes et montants."])])
    general(c, 24, "Recette détaillée : exploitation", [
      ("T07 — Droits et reprise", ["Connecter un vendeur sans droit d’administration. Tenter de modifier les paramètres protégés. Attendu : refus, même si l’action est appelée directement.",
       "Valider une vente, fermer puis rouvrir l’application. Vérifier la persistance de la vente et du stock."]),
      ("T08 — Sauvegarde", ["Créer une sauvegarde chiffrée de la base de test. Sur un autre poste compatible, restaurer une copie avec la phrase secrète.",
       "Comparer nombre de produits, quantités, ventes, dettes et caisse. Documenter la version et le résultat. Ne pas utiliser de données réelles pour cet essai."]),
      ("T09 — Synchronisation conditionnelle", ["Sur deux appareils de test, interrompre le réseau pendant une opération puis le rétablir. Rejouer la synchronisation.",
       "Tester deux ventes concurrentes du dernier article selon la politique approuvée. Attendu : aucun doublon, conflit visible et stock explicable."])])
    general(c, 25, "Fiches de suivi à réutiliser", [
      ("Fiche de recette", ["Renseigner identifiant du test, version, plateforme, appareil, date et opérateur.",
       "Décrire les données initiales et les étapes. Noter résultat attendu, résultat constaté, preuve et statut réussi, échoué ou non applicable.",
       "Pour un échec, créer un incident avec impact, responsable et date du nouvel essai."]),
      ("Fiche de sprint", ["Renseigner numéro, objectif, dates, responsable et exigences retenues. Associer chaque tâche à son critère d’acceptation.",
       "En revue, présenter la démonstration, les tests, les écarts restants et les décisions. Reporter les tâches non acceptées avec leur justification."]),
      ("Décision de livraison", ["Consigner version, périmètre, limites, incidents ouverts et procédure de récupération. Faire enregistrer la décision par le responsable.",
       "Décisions possibles : poursuivre, corriger puis retester, prolonger le pilote ou suspendre la diffusion."])])
    general(c, 26, "Personnalisation par activité", [
      ("Socle commun", ["Tous les profils utilisent catalogue, mouvements, achats, ventes, caisse et inventaire. Le propriétaire peut choisir « Autre activité » et configurer ses catégories et unités.",
       "Profils proposés pour validation : quincaillerie (visserie, outils, plomberie ; pièce et carton), alimentation (épicerie ; unité et kilogramme), vêtements (habillement ; tailles et couleurs), électronique (appareils et accessoires ; séries si disponibles)."]),
      ("Paramètres et activation", ["Proposer catégories, unités, seuils et tarifs selon les besoins validés. Personnaliser les coordonnées des documents et la visibilité des modules disponibles.",
       "Les variantes, lots, séries et péremptions nécessitent des règles et une recette sectorielle. Leur présence dans un profil ne garantit pas leur disponibilité.",
       "Le changement de profil présente un aperçu. Il préserve produits, historiques et droits. Garder accessibles les opérations nécessaires aux dossiers existants."]),
      ("Recette de personnalisation", ["Créer un commerce quincaillerie, ajouter un produit, puis changer de profil. Vérifier la conservation du produit, du stock et de l’historique.",
       "Modifier les catégories proposées et redémarrer. Vérifier la persistance. Tenter une modification sans droit et vérifier le refus.",
       "Tester un second profil sur données fictives. Consigner les options disponibles et celles reportées. Une activité réglementée demande une analyse dédiée."])])
    c.save()

if __name__ == "__main__":
    main()
