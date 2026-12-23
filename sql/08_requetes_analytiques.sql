/* =====================================================================
   Projet  : BI06 - Script 08_requetes_analytiques.sql
   Objet   : 5 requetes analytiques + 4 KPI (partie D)
   Seuil d'alerte thermique : 40 C sur le maximum journalier d'un serveur.
   C'est un seuil de surveillance choisi par le groupe, pas une norme.
   ===================================================================== */
USE BI06_DW;
GO

/* R1 - Evolution mensuelle par site (charge, temperature, energie) */
WITH m AS (
    SELECT s.nom_site, d.mois, d.nom_mois,
           AVG(f.charge_cpu_moy_pct) AS cpu_moy,
           AVG(f.temperature_moy_c)  AS temp_moy,
           SUM(f.energie_kwh)        AS energie_kwh,
           COUNT(DISTINCT d.date_sk) AS nb_jours
    FROM dbo.FAIT_RELEVE_JOUR f
    JOIN dbo.DIM_DATE  d ON d.date_sk  = f.date_sk
    JOIN dbo.DIM_SALLE s ON s.salle_sk = f.salle_sk
    GROUP BY s.nom_site, d.mois, d.nom_mois
)
SELECT nom_site, mois, nom_mois,
       CAST(cpu_moy AS DECIMAL(5,1))                AS cpu_moy_pct,
       CAST(temp_moy AS DECIMAL(5,1))               AS temp_moy_c,
       CAST(energie_kwh AS DECIMAL(12,0))           AS energie_kwh,
       CAST(energie_kwh / nb_jours AS DECIMAL(12,1)) AS energie_kwh_par_jour
FROM m
ORDER BY nom_site, mois;
GO

/* R2 - Classement des salles a surveiller */
WITH salle AS (
    SELECT s.code_salle, s.nom_site, s.type_refroidissement,
           AVG(f.charge_cpu_moy_pct) AS cpu_moy,
           AVG(f.temperature_moy_c)  AS temp_moy,
           MAX(f.temperature_max_c)  AS temp_max,
           100.0 * SUM(CASE WHEN f.temperature_max_c >= 40 THEN 1 ELSE 0 END) / COUNT(*) AS taux_alerte
    FROM dbo.FAIT_RELEVE_JOUR f
    JOIN dbo.DIM_SALLE s ON s.salle_sk = f.salle_sk
    GROUP BY s.code_salle, s.nom_site, s.type_refroidissement
)
SELECT RANK() OVER (ORDER BY taux_alerte DESC, temp_moy DESC) AS rang,
       code_salle, nom_site, type_refroidissement,
       CAST(cpu_moy AS DECIMAL(5,1))     AS cpu_moy_pct,
       CAST(temp_moy AS DECIMAL(5,1))    AS temp_moy_c,
       temp_max                          AS temp_max_c,
       CAST(taux_alerte AS DECIMAL(5,1)) AS taux_alerte_pct,
       CASE WHEN taux_alerte >= 50 THEN 'Critique'
            WHEN taux_alerte >= 10 THEN 'A surveiller'
            ELSE 'Normale' END           AS priorite
FROM salle
ORDER BY rang, code_salle;
GO

/* R3 - Controles de refroidissement par salle et trimestre */
SELECT s.code_salle, d.trimestre,
       COUNT(*)                                          AS nb_controles,
       CAST(AVG(c.temperature_ambiante_c) AS DECIMAL(5,1)) AS ambiance_moy_c,
       CAST(AVG(c.humidite_pct) AS DECIMAL(5,1))           AS humidite_moy_pct,
       CAST(SUM(c.energie_froid_kwh) AS DECIMAL(10,0))     AS energie_froid_kwh
FROM dbo.FAIT_CONTROLE_FROID c
JOIN dbo.DIM_DATE  d ON d.date_sk  = c.date_sk
JOIN dbo.DIM_SALLE s ON s.salle_sk = c.salle_sk
GROUP BY s.code_salle, d.trimestre
ORDER BY s.code_salle, d.trimestre;
GO

/* R4 - Equipements face a l'ambiance (les deux faits, au grain jour x salle)
   Chaque fait est agrege SEPAREMENT avant la jointure : sinon un controle
   serait compte une fois par serveur (double comptage).                   */
WITH equip AS (
    SELECT date_sk, salle_sk, AVG(temperature_moy_c) AS temp_equip, AVG(charge_cpu_moy_pct) AS cpu
    FROM dbo.FAIT_RELEVE_JOUR GROUP BY date_sk, salle_sk
),
amb AS (
    SELECT date_sk, salle_sk, AVG(temperature_ambiante_c) AS temp_amb
    FROM dbo.FAIT_CONTROLE_FROID GROUP BY date_sk, salle_sk
)
SELECT s.code_salle,
       COUNT(*)                                              AS nb_jours_compares,
       CAST(AVG(e.cpu) AS DECIMAL(5,1))                      AS cpu_moy_pct,
       CAST(AVG(e.temp_equip) AS DECIMAL(5,1))               AS temp_equipements_c,
       CAST(AVG(a.temp_amb) AS DECIMAL(5,1))                 AS temp_ambiance_c,
       CAST(AVG(e.temp_equip - a.temp_amb) AS DECIMAL(5,1))  AS ecart_moy_c
FROM equip e
JOIN amb a ON a.date_sk = e.date_sk AND a.salle_sk = e.salle_sk
JOIN dbo.DIM_SALLE s ON s.salle_sk = e.salle_sk
GROUP BY s.code_salle
ORDER BY ecart_moy_c DESC;
GO

/* R5 - Salles sous-utilisees : energie consommee pour une charge faible */
WITH salle AS (
    SELECT s.code_salle, s.nom_site,
           AVG(f.charge_cpu_moy_pct)    AS cpu_moy,
           SUM(f.energie_kwh)           AS energie_kwh,
           COUNT(DISTINCT f.serveur_sk) AS nb_serveurs
    FROM dbo.FAIT_RELEVE_JOUR f
    JOIN dbo.DIM_SALLE s ON s.salle_sk = f.salle_sk
    GROUP BY s.code_salle, s.nom_site
)
SELECT code_salle, nom_site, nb_serveurs,
       CAST(cpu_moy AS DECIMAL(5,1))      AS cpu_moy_pct,
       CAST(energie_kwh AS DECIMAL(12,0)) AS energie_kwh,
       CAST(100.0 * energie_kwh / SUM(energie_kwh) OVER () AS DECIMAL(5,2)) AS part_energie_pct,
       CASE WHEN cpu_moy < 30 THEN 'Consolidation a etudier' ELSE '-' END AS action
FROM salle
ORDER BY cpu_moy;
GO

/* ===================== LES 4 KPI ===================== */
SELECT
    -- KPI 1 : energie totale des serveurs (kWh)
    (SELECT CAST(SUM(energie_kwh) AS DECIMAL(14,0)) FROM dbo.FAIT_RELEVE_JOUR) AS kpi1_energie_it_kwh,
    -- KPI 2 : charge CPU moyenne (%)
    (SELECT CAST(AVG(charge_cpu_moy_pct) AS DECIMAL(5,1)) FROM dbo.FAIT_RELEVE_JOUR) AS kpi2_charge_cpu_pct,
    -- KPI 3 : part des jours-serveur dont le maximum atteint 40 C
    (SELECT CAST(100.0 * SUM(CASE WHEN temperature_max_c >= 40 THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1))
     FROM dbo.FAIT_RELEVE_JOUR) AS kpi3_taux_alerte_pct,
    -- KPI 4 : ecart moyen equipements - ambiance, au grain jour x salle
    (SELECT CAST(AVG(e.t - a.t) AS DECIMAL(5,1))
     FROM (SELECT date_sk, salle_sk, AVG(temperature_moy_c) AS t FROM dbo.FAIT_RELEVE_JOUR GROUP BY date_sk, salle_sk) e
     JOIN (SELECT date_sk, salle_sk, AVG(temperature_ambiante_c) AS t FROM dbo.FAIT_CONTROLE_FROID GROUP BY date_sk, salle_sk) a
       ON a.date_sk = e.date_sk AND a.salle_sk = e.salle_sk) AS kpi4_ecart_thermique_c;
GO
