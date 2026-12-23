/* =====================================================================
   Projet  : BI06 - Script 06_run_etl.sql
   Objet   : Execution de l'ETL complet (rejouable autant de fois que voulu)
   AVANT   : copier le CSV dans C:\BI06\data\ (ou modifier le chemin).
             Eviter Bureau/Documents : le service SQL Server n'y a pas acces.
   ===================================================================== */
USE BI06_ODS;
GO
EXEC dbo.usp_ETL_complet
     @chemin_csv = N'C:\BI06\data\controles_refroidissement_externes.csv';
GO

-- Bilan qualite du CSV : a copier dans le rapport
SELECT * FROM dbo.ods_corrections ORDER BY id_stg;
SELECT * FROM dbo.ods_quarantaine ORDER BY id_stg;
SELECT * FROM dbo.ods_rejets      ORDER BY id_stg;
GO
