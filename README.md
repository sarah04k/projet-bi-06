# Projet BI 06 — Pilotage des performances d'un Data Center

UMMTO — Département Informatique — 5e année Ingénieur Réseaux — Module BI 2026/2027

**Réalisé par** : KRIM Sara, BOUAZZA Anella, OUCHERIF Keltoum, KADI Massilva

**Encadré par** : Mme S. LAZIB, Mme R. LACHI

## Objectif

Consolider les relevés des serveurs (charge CPU, température, consommation) et les contrôles de refroidissement (fichier CSV externe) dans un entrepôt de données, afin d'identifier les salles à surveiller et de justifier des recommandations énergétiques.

## Architecture

```
BI06_OLTP (source 1) ──┐
                       ├──> BI06_ODS (staging, qualité, journal) ──> BI06_DW (entrepôt) ──> Power BI
Fichier CSV (source 2) ┘
```

## Organisation du dépôt

| Dossier | Contenu |
|---|---|
| `data/` | Fichier CSV original, non modifié |
| `sql/` | Scripts numérotés dans l'ordre d'exécution |
| `docs/` | Sujet, MCD et MLD de l'OLTP |
| `dashboard/` | Tableau de bord Power BI (`BI06_dashboard.pbix`) et guide de construction |
| `rapport/` | Rapport du projet |

## Prérequis

- SQL Server 2017 ou plus récent, et SSMS
- Power BI Desktop
- Une connexion ayant le rôle `sysadmin` (nécessaire pour `BULK INSERT`)

## Reproduire le projet

1. Créer le dossier `C:\BI06\data\` et y copier `data/controles_refroidissement_externes.csv`.
2. Dans SSMS, ouvrir et exécuter (F5) les scripts dans l'ordre :

| Script | Rôle | Résultat attendu |
|---|---|---|
| `01_create_oltp.sql` | Crée `BI06_OLTP` | 5 tables |
| `02_seed_oltp.sql` | Génère les données | 3 sites, 60 salles, 180 baies, 720 serveurs, 760 644 relevés |
| `03_create_dw.sql` | Crée `BI06_DW` | 4 dimensions, 2 faits |
| `04_create_ods.sql` | Crée `BI06_ODS`, ajoute l'énergie en kWh | staging, qualité, journal |
| `05_create_etl.sql` | Crée les procédures ETL | 6 procédures |
| `06_run_etl.sql` | Exécute l'ETL | journal, corrections, quarantaine, rejets |
| `07_controles_qualite.sql` | Vérifie le chargement | 10 lignes `OK` |
| `08_requetes_analytiques.sql` | 5 requêtes et 4 KPI | tableaux de résultats |

`06_run_etl.sql` peut être relancé sans créer de doublons : les faits sont vidés puis rechargés, les dimensions mises à jour. Si `03` est relancé, relancer aussi `04`, `05` et `06`.

## Bilan qualité du fichier CSV

| Traitement | Lignes | Références |
|---|---|---|
| Lues | 100 | |
| Chargées sans correction | 91 | |
| Corrigées puis chargées | 4 | CTL-014 et CTL-022 (format de date), CTL-061 (statut), CTL-072 (code salle) |
| Mises en quarantaine | 4 | CTL-009 (salle inconnue), CTL-028 (énergie manquante), CTL-035 (énergie négative), CTL-052 2e occurrence (référence déjà utilisée) |
| Rejetées | 1 | CTL-042 (doublon exact) |
| **Total chargé dans l'entrepôt** | **95** | |

## Limites

- Les données OLTP sont simulées : les contrastes entre salles viennent du générateur.
- Le CSV ne couvre que les salles SAL-001 à SAL-008 : l'écart équipements/ambiance n'est pas connu pour les 52 autres.
- Un contrôle est ponctuel alors que les relevés sont agrégés sur la journée : la comparaison est descriptive et ne prouve pas de causalité.
- La période couverte par `energie_froid_kwh` n'est pas précisée dans la source : aucun PUE n'est calculé.
- La date `03-04-2026` (CTL-022) est lue JJ-MM-AAAA, soit le 3 avril, par convention.
