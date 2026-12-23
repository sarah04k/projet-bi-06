/* =====================================================================
   Projet  : BI06 - Script 07_controles_qualite.sql
   Objet   : Controles apres chargement. Tous doivent afficher OK.
   ===================================================================== */
USE BI06_ODS;
GO
WITH controles AS (
    SELECT 1 AS num, N'Salles : OLTP = DIM_SALLE' AS controle,
           (SELECT COUNT(*) FROM BI06_OLTP.dbo.SALLE) AS attendu,
           (SELECT COUNT(*) FROM BI06_DW.dbo.DIM_SALLE) AS obtenu
    UNION ALL SELECT 2, N'Serveurs : OLTP = DIM_SERVEUR',
           (SELECT COUNT(*) FROM BI06_OLTP.dbo.SERVEUR), (SELECT COUNT(*) FROM BI06_DW.dbo.DIM_SERVEUR)
    UNION ALL SELECT 3, N'Jours de DIM_DATE',
           181, (SELECT COUNT(*) FROM BI06_DW.dbo.DIM_DATE)
    UNION ALL SELECT 4, N'Releves : OLTP = somme de nb_releves',
           (SELECT COUNT(*) FROM BI06_OLTP.dbo.RELEVE), (SELECT SUM(nb_releves) FROM BI06_DW.dbo.FAIT_RELEVE_JOUR)
    UNION ALL SELECT 5, N'Puissance cumulee (W) : OLTP = DW',
           (SELECT SUM(consommation_w) FROM BI06_OLTP.dbo.RELEVE), (SELECT SUM(consommation_totale_w) FROM BI06_DW.dbo.FAIT_RELEVE_JOUR)
    UNION ALL SELECT 6, N'CSV : lus = valides + quarantaine + rejets',
           (SELECT COUNT(*) FROM dbo.stg_controles_refroidissement),
           (SELECT COUNT(*) FROM dbo.ods_controles_refroidissement)
         + (SELECT COUNT(*) FROM dbo.ods_quarantaine) + (SELECT COUNT(*) FROM dbo.ods_rejets)
    UNION ALL SELECT 7, N'Controles : ODS = FAIT_CONTROLE_FROID',
           (SELECT COUNT(*) FROM dbo.ods_controles_refroidissement), (SELECT COUNT(*) FROM BI06_DW.dbo.FAIT_CONTROLE_FROID)
    UNION ALL SELECT 8, N'Energie froid (kWh) : ODS = DW',
           (SELECT SUM(energie_froid_kwh) FROM dbo.ods_controles_refroidissement), (SELECT SUM(energie_froid_kwh) FROM BI06_DW.dbo.FAIT_CONTROLE_FROID)
    UNION ALL SELECT 9, N'Jours x serveur incomplets (nb_releves <> 6)',
           0, (SELECT COUNT(*) FROM BI06_DW.dbo.FAIT_RELEVE_JOUR WHERE nb_releves <> 6)
    UNION ALL SELECT 10, N'Salle du fait differente de la salle du serveur',
           0, (SELECT COUNT(*) FROM BI06_DW.dbo.FAIT_RELEVE_JOUR f
               JOIN BI06_DW.dbo.DIM_SERVEUR s ON s.serveur_sk = f.serveur_sk
               JOIN BI06_DW.dbo.DIM_SALLE sa  ON sa.salle_sk  = f.salle_sk
               WHERE s.code_salle <> sa.code_salle)
)
SELECT num, controle, attendu, obtenu, CASE WHEN attendu = obtenu THEN 'OK' ELSE 'KO' END AS resultat
FROM controles
ORDER BY num;
GO
