# Système de préfixes par catégorie - QSM

**Version** : 1.14.0+29  
**Date** : 30 décembre 2026

## 📋 Overview

Ce système permet de générer automatiquement des références de produits (SKU) compréhensibles et séquentielles basées sur la catégorie du produit.

## 🎯 Fonctionnement

### Format des références générées

```
{PRÉFIXE}-{SÉQUENCE}
```

**Exemples** :
- `CIM-0001` (Ciment)
- `FER-0001` (Fer et acier)
- `PLB-0001` (Plomberie)
- `ELEC-0001` (Électricité)
- `PROD-0001` (Sans préfixe de catégorie)

### Préfixes par défaut

Les catégories existantes reçoivent automatiquement ces préfixes :

| Catégorie | Préfixe | Exemple de SKU |
|----------|---------|----------------|
| Ciment et liants | CIM | CIM-0001, CIM-0002 |
| Fer et acier | FER | FER-0001, FER-0002 |
| Plomberie | PLB | PLB-0001, PLB-0002 |
| Électricité | ELEC | ELEC-0001, ELEC-0002 |
| Outillage | OUT | OUT-0001, OUT-0002 |
| Peinture | PEINT | PEINT-0001, PEINT-0002 |
| Divers | DIV | DIV-0001, DIV-0002 |

## 🔧 Configuration

### Définir un préfixe pour une catégorie

Si vous créez une nouvelle catégorie ou souhaitez modifier le préfixe :

**Via le code** :
```dart
await repository.setCategorySkuPrefix(categoryId, 'MON_PREFIX');
```

**Règles des préfixes** :
- 2 à 6 caractères
- Lettres majuscules et chiffres uniquement
- Exemples valides : `VIS`, `BOIS`, `PAINT`, `TOOLS`
- Exemples invalides : `v`, `vis`, `VIS-`, `1234567`

### Créer une catégorie avec préfixe

```dart
await repository.addCategory('Visserie', skuPrefix: 'VIS');
```

## 📝 Utilisation

### Mode simplifié (Commerce)

En mode Commerce simplifié :
1. Créez un nouveau produit
2. Sélectionnez une catégorie
3. Laissez le champ **Référence** vide
4. QSM génère automatiquement : `{PRÉFIXE}-{SÉQUENCE}`

**Exemple** :
- Catégorie : "Ciment et liants" (préfixe CIM)
- Référence générée : `CIM-0001`
- Produit suivant : `CIM-0002`

### Mode avancé

En mode avancé :
- Vous pouvez toujours saisir manuellement la référence
- La génération automatique n'est utilisée que si le champ est vide

### Référence manuelle

Vous pouvez toujours saisir votre propre référence :
- `VIS-M6-100`
- `BOIS-PIN-2x4`
- `PEINT-BLANC-5L`

## 🔄 Migration

### Bases de données existantes

Lors de la mise à jour vers v1.14.0+29 :
1. La colonne `sku_prefix` est ajoutée à la table `categories`
2. Les catégories existantes reçoivent automatiquement un préfixe par défaut
3. Les produits existants conservent leur SKU actuel
4. Les nouveaux produits utiliseront le nouveau système

### Nouvelles installations

Les catégories par défaut sont créées avec leurs préfixes dès l'installation.

## 🛠️ Personnalisation

### Modifier les préfixes par défaut

Pour modifier les préfixes par défaut, éditez le fichier :
`lib/data/category_sku_prefix_migration.dart`

```dart
final defaultPrefixes = {
  'Ciment et liants': 'CIM',
  'Fer et acier': 'FER',
  'Plomberie': 'PLB',
  'Électricité': 'ELEC',
  'Outillage': 'OUT',
  'Peinture': 'PEINT',
  'Divers': 'DIV',
  // Ajoutez vos propres catégories ici
  'Visserie': 'VIS',
  'Bois': 'BOIS',
};
```

### Ajouter une nouvelle catégorie avec préfixe

Via l'interface (future) :
1. Administration → Catégories
2. Nouvelle catégorie
3. Saisir le nom et le préfixe

## ✅ Avantages

1. **Références lisibles** : Plus de UUID comme `QSM-550e8400-e29b...`
2. **Organisation par catégorie** : Facile d'identifier le type de produit
3. **Séquence automatique** : Pas besoin de réfléchir au numéro suivant
4. **Flexible** : Possibilité de saisir manuellement si nécessaire
5. **Personnalisable** : Adaptable à votre activité

## 📊 Exemples d'utilisation

### Quincaillerie

| Catégorie | Préfixe | Produits |
|----------|---------|----------|
| Visserie | VIS | VIS-0001, VIS-0002 |
| Bois | BOIS | BOIS-0001, BOIS-0002 |
| Peinture | PEINT | PEINT-0001, PEINT-0002 |
| Électricité | ELEC | ELEC-0001, ELEC-0002 |

### Alimentation

| Catégorie | Préfixe | Produits |
|----------|---------|----------|
| Fruits | FRUIT | FRUIT-0001, FRUIT-0002 |
| Légumes | LEG | LEG-0001, LEG-0002 |
| Viandes | VIAN | VIAN-0001, VIAN-0002 |

### Électronique

| Catégorie | Préfixe | Produits |
|----------|---------|----------|
| Smartphones | PHONE | PHONE-0001, PHONE-0002 |
| Ordinateurs | PC | PC-0001, PC-0002 |
| Accessoires | ACC | ACC-0001, ACC-0002 |

## 🔍 Recherche

Les produits restent recherchables par :
- Nom du produit
- Référence (SKU)
- Code-barres
- Catégorie

Les nouveaux préfixes ne changent rien à la recherche.

## ⚠️ Notes importantes

1. **Préfixes uniques** : Assurez-vous que les préfixes sont différents pour éviter les confusions
2. **Longueur des préfixes** : Maximum 6 caractères pour laisser de la place à la séquence
3. **Séquence** : La séquence est globale par préfixe, pas par catégorie
4. **Compatibilité** : Les produits existants avec des références manuelles ne sont pas affectés

## 🚞 Prochaines améliorations

- Interface graphique pour configurer les préfixes
- Possibilité de réinitialiser les séquences
- Préfixes multi-langues
- Validation des préfixes en temps réel

---

**Pour plus d'informations**, consultez le code source :
- `lib/data/product_repository.dart` - Fonctions de génération SKU
- `lib/data/category_sku_prefix_migration.dart` - Migration des préfixes
- `lib/widgets/product_form.dart` - Formulaire produit
