# Construire le tableau de bord Power BI

## 1. Connexion

1. Power BI Desktop > **Obtenir des données** > **SQL Server**.
2. Serveur : `localhost` — Base : `BI06_DW` — Mode : **Importer**.
3. Cocher les 6 tables (`DIM_*` et `FAIT_*`) > **Charger**.

## 2. Relations (vue Modèle)

Toutes en 1 vers plusieurs, filtre à sens unique (dimension vers fait) :

| Dimension | Fait | Colonne |
|---|---|---|
| DIM_DATE | FAIT_RELEVE_JOUR et FAIT_CONTROLE_FROID | date_sk |
| DIM_SALLE | FAIT_RELEVE_JOUR et FAIT_CONTROLE_FROID | salle_sk |
| DIM_SERVEUR | FAIT_RELEVE_JOUR | serveur_sk |
| DIM_TECHNICIEN | FAIT_CONTROLE_FROID | technicien_sk |

Ne pas relier les deux faits entre eux, ni DIM_SERVEUR à DIM_SALLE.
Sélectionner `nom_mois` > **Trier par colonne** > `mois`.

## 3. Mesures (une par une, bouton Nouvelle mesure)

```dax
Energie IT kWh = SUM(FAIT_RELEVE_JOUR[energie_kwh])
```
```dax
Charge CPU moy = AVERAGE(FAIT_RELEVE_JOUR[charge_cpu_moy_pct])
```
```dax
Temperature moy = AVERAGE(FAIT_RELEVE_JOUR[temperature_moy_c])
```
```dax
Taux alerte = DIVIDE(CALCULATE(COUNTROWS(FAIT_RELEVE_JOUR), KEEPFILTERS(FAIT_RELEVE_JOUR[temperature_max_c] >= 40)), COUNTROWS(FAIT_RELEVE_JOUR))
```
```dax
Ambiance moy = AVERAGE(FAIT_CONTROLE_FROID[temperature_ambiante_c])
```
```dax
Ecart thermique = AVERAGEX(SUMMARIZE(FAIT_CONTROLE_FROID, DIM_DATE[date_sk], DIM_SALLE[salle_sk]), [Temperature moy] - [Ambiance moy])
```

Mettre `Taux alerte` au format pourcentage. Les 4 KPI doivent être égaux à ceux du script `08`.

## 4. Page unique du tableau de bord

| Zone | Visuel | Champs |
|---|---|---|
| Haut | 4 cartes | Energie IT kWh, Charge CPU moy, Taux alerte, Ecart thermique |
| Gauche | Segments | nom_site, nom_mois |
| Centre gauche | Courbe | Axe : nom_mois — Valeur : Temperature moy — Légende : nom_site |
| Centre droit | Barres horizontales | Axe : code_salle — Valeur : Taux alerte — Filtre : 10 premiers |
| Bas gauche | Nuage de points | Détails : code_salle — X : Charge CPU moy — Y : Temperature moy — Taille : Energie IT kWh |
| Bas droit | Histogramme groupé | Axe : code_salle — Valeurs : Temperature moy, Ambiance moy — Filtre : Ambiance moy n'est pas vide |

Enregistrer sous `dashboard/BI06_dashboard.pbix` et exporter aussi en PDF.
