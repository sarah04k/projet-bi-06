/* =====================================================================
   Projet  : BI06 - Data Warehouse Data Center
   Script  : 05_create_etl.sql
   Objet   : Procedures ETL (Extraction, Qualite, Chargement)
   Prerequis : 04 execute
   Ce script CREE les procedures ; c'est le script 06 qui les EXECUTE.
   ===================================================================== */
USE BI06_ODS;
GO

/* =====================================================================
   ETAPE 1 - EXTRACTION OLTP -> staging (copie complete)
   ===================================================================== */
CREATE OR ALTER PROCEDURE dbo.usp_1_extraire_oltp @id_execution INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @n INT;

    TRUNCATE TABLE dbo.stg_SITE;
    INSERT dbo.stg_SITE (id_site, nom, ville)
    SELECT id_site, nom, ville FROM BI06_OLTP.dbo.SITE;
    SET @n = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut)
    VALUES (@id_execution, N'1-Extraction OLTP', N'stg_SITE', @n, @n, N'OK');

    TRUNCATE TABLE dbo.stg_SALLE;
    INSERT dbo.stg_SALLE (code_salle, nom, id_site, etage, surface_m2, type_refroidissement, date_mise_service)
    SELECT code_salle, nom, id_site, etage, surface_m2, type_refroidissement, date_mise_service
    FROM BI06_OLTP.dbo.SALLE;
    SET @n = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut)
    VALUES (@id_execution, N'1-Extraction OLTP', N'stg_SALLE', @n, @n, N'OK');

    TRUNCATE TABLE dbo.stg_BAIE;
    INSERT dbo.stg_BAIE (id_baie, code_salle, numero_baie, capacite_u, puissance_max_kw)
    SELECT id_baie, code_salle, numero_baie, capacite_u, puissance_max_kw FROM BI06_OLTP.dbo.BAIE;
    SET @n = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut)
    VALUES (@id_execution, N'1-Extraction OLTP', N'stg_BAIE', @n, @n, N'OK');

    TRUNCATE TABLE dbo.stg_SERVEUR;
    INSERT dbo.stg_SERVEUR (id_serveur, id_baie, hostname, modele, role_serveur, nb_coeurs,
                            puissance_nominale_w, date_installation, date_hors_service, statut)
    SELECT id_serveur, id_baie, hostname, modele, role_serveur, nb_coeurs,
           puissance_nominale_w, date_installation, date_hors_service, statut
    FROM BI06_OLTP.dbo.SERVEUR;
    SET @n = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut)
    VALUES (@id_execution, N'1-Extraction OLTP', N'stg_SERVEUR', @n, @n, N'OK');

    TRUNCATE TABLE dbo.stg_RELEVE;
    INSERT dbo.stg_RELEVE WITH (TABLOCK)
           (id_releve, id_serveur, horodatage, charge_cpu_pct, temperature_c, consommation_w)
    SELECT id_releve, id_serveur, horodatage, charge_cpu_pct, temperature_c, consommation_w
    FROM BI06_OLTP.dbo.RELEVE;
    SET @n = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut)
    VALUES (@id_execution, N'1-Extraction OLTP', N'stg_RELEVE', @n, @n, N'OK');
END;
GO

/* =====================================================================
   ETAPE 2 - EXTRACTION CSV -> staging (texte brut, fichier non modifie)
   ===================================================================== */
CREATE OR ALTER PROCEDURE dbo.usp_2_extraire_csv @id_execution INT, @chemin_csv NVARCHAR(400)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @n INT, @sql NVARCHAR(MAX);

    TRUNCATE TABLE dbo.stg_controles_refroidissement;

    -- BULK INSERT n'accepte pas de variable pour le chemin : SQL dynamique
    SET @sql = N'BULK INSERT dbo.v_import_controles FROM N'''
             + REPLACE(@chemin_csv, N'''', N'''''')
             + N''' WITH (FORMAT = ''CSV'', CODEPAGE = ''65001'', FIRSTROW = 2,
                          FIELDTERMINATOR = '';'', ROWTERMINATOR = ''0x0d0a'',
                          MAXERRORS = 0, TABLOCK);';
    EXEC sys.sp_executesql @sql;

    SELECT @n = COUNT(*) FROM dbo.stg_controles_refroidissement;
    IF @n = 0 THROW 50001, N'Le fichier CSV ne contient aucune ligne.', 1;

    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut)
    VALUES (@id_execution, N'2-Extraction CSV', N'stg_controles_refroidissement', @n, @n, N'OK');
END;
GO

/* =====================================================================
   ETAPE 3 - QUALITE du CSV : correction / quarantaine / rejet

   CORRECTION  (la vraie valeur se deduit sans ambiguite)
     C1 espaces et casse du code salle            ' sal-008 ' -> SAL-008
     C2 date JJ/MM/AAAA ou JJ-MM-AAAA             -> AAAA-MM-JJ
     C3 espaces et casse du statut                '  valide ' -> Valide
   QUARANTAINE (ligne suspecte, a verifier par la maintenance)
     Q1 salle absente du referentiel OLTP         Q2 date illisible ou hors periode
     Q3 energie manquante                         Q4 energie negative ou non numerique
     Q5 temperature / humidite hors limites       Q6 reference, technicien ou statut invalide
     Q7 reference deja utilisee par un AUTRE controle (la 1re ligne est gardee)
   REJET
     R1 doublon exact d'une ligne deja lue
   ===================================================================== */
CREATE OR ALTER PROCEDURE dbo.usp_3_qualite_csv @id_execution INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @lus INT, @ok INT, @corr INT, @quar INT, @rej INT;
    DECLARE @valide NVARCHAR(20) = N'Valid' + NCHAR(233);   -- "Valide" avec accent

    TRUNCATE TABLE dbo.ods_controles_refroidissement;
    TRUNCATE TABLE dbo.ods_corrections;
    TRUNCATE TABLE dbo.ods_quarantaine;
    TRUNCATE TABLE dbo.ods_rejets;
    DROP TABLE IF EXISTS #ctl;

    /* 3.1 Harmonisation des formats */
    SELECT s.id_stg,
           UPPER(TRIM(s.ref_controle)) AS ref_controle,
           UPPER(TRIM(s.code_salle))   AS code_salle,
           CASE WHEN TRIM(s.date_controle) LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'
                     THEN TRY_CONVERT(DATE, TRIM(s.date_controle), 23)
                WHEN TRIM(s.date_controle) LIKE '[0-9][0-9]/[0-9][0-9]/[0-9][0-9][0-9][0-9]'
                     THEN TRY_CONVERT(DATE, TRIM(s.date_controle), 103)
                WHEN TRIM(s.date_controle) LIKE '[0-9][0-9]-[0-9][0-9]-[0-9][0-9][0-9][0-9]'
                     THEN TRY_CONVERT(DATE, TRIM(s.date_controle), 105)
           END AS date_controle,
           NULLIF(TRIM(s.technicien), N'') AS technicien,
           TRY_CONVERT(DECIMAL(5,2),  NULLIF(REPLACE(TRIM(s.temperature_ambiante), N',', N'.'), N'')) AS temperature_ambiante_c,
           TRY_CONVERT(DECIMAL(5,2),  NULLIF(REPLACE(TRIM(s.humidite),             N',', N'.'), N'')) AS humidite_pct,
           TRY_CONVERT(DECIMAL(10,2), NULLIF(REPLACE(TRIM(s.energie_froid),        N',', N'.'), N'')) AS energie_froid_kwh,
           NULLIF(TRIM(s.energie_froid), N'') AS energie_texte,
           CASE WHEN LOWER(TRIM(s.statut_controle)) = LOWER(@valide) THEN @valide END AS statut_controle,
           CAST(NULL AS NVARCHAR(200)) AS motif_quarantaine,
           CAST(NULL AS NVARCHAR(200)) AS motif_rejet
    INTO #ctl
    FROM dbo.stg_controles_refroidissement s;

    SELECT @lus = COUNT(*) FROM #ctl;

    /* 3.2 R1 : doublons exacts */
    WITH d AS (
        SELECT motif_rejet,
               ROW_NUMBER() OVER (PARTITION BY ref_controle, code_salle, date_controle, technicien,
                                               temperature_ambiante_c, humidite_pct, energie_texte, statut_controle
                                  ORDER BY id_stg) AS rang
        FROM #ctl
    )
    UPDATE d SET motif_rejet = N'R1 - Doublon exact' WHERE rang > 1;

    /* 3.3 Q1 a Q6 : valeurs manquantes ou invalides */
    UPDATE c
    SET motif_quarantaine =
        CASE WHEN c.ref_controle IS NULL OR c.ref_controle NOT LIKE 'CTL-[0-9][0-9][0-9]'
                  THEN N'Q6 - Reference de controle invalide'
             WHEN NOT EXISTS (SELECT 1 FROM dbo.stg_SALLE sa WHERE sa.code_salle = c.code_salle)
                  THEN N'Q1 - Salle absente du referentiel OLTP'
             WHEN c.date_controle IS NULL
                  THEN N'Q2 - Date illisible'
             WHEN c.date_controle < '20260101' OR c.date_controle > '20260630'
                  THEN N'Q2 - Date hors periode janvier-juin 2026'
             WHEN c.energie_texte IS NULL
                  THEN N'Q3 - Energie froid manquante'
             WHEN c.energie_froid_kwh IS NULL
                  THEN N'Q4 - Energie froid non numerique'
             WHEN c.energie_froid_kwh < 0
                  THEN N'Q4 - Energie froid negative'
             WHEN c.temperature_ambiante_c IS NULL OR c.temperature_ambiante_c NOT BETWEEN 0 AND 50
                  THEN N'Q5 - Temperature ambiante manquante ou hors limites'
             WHEN c.humidite_pct IS NULL OR c.humidite_pct NOT BETWEEN 0 AND 100
                  THEN N'Q5 - Humidite manquante ou hors limites'
             WHEN c.technicien IS NULL
                  THEN N'Q6 - Technicien manquant'
             WHEN c.statut_controle IS NULL
                  THEN N'Q6 - Statut inconnu'
        END
    FROM #ctl c
    WHERE c.motif_rejet IS NULL;

    /* 3.4 Q7 : meme reference, contenu different */
    WITH k AS (
        SELECT motif_quarantaine, ROW_NUMBER() OVER (PARTITION BY ref_controle ORDER BY id_stg) AS rang
        FROM #ctl
        WHERE motif_rejet IS NULL AND motif_quarantaine IS NULL
    )
    UPDATE k SET motif_quarantaine = N'Q7 - Reference deja utilisee par un autre controle' WHERE rang > 1;

    /* 3.5 Trace des corrections (lignes conservees uniquement).
       Les barres | rendent visibles les espaces ; BIN2 distingue la casse. */
    INSERT dbo.ods_corrections (id_stg, ref_controle, champ, valeur_brute, valeur_corrigee, regle)
    SELECT c.id_stg, c.ref_controle, x.champ, x.brut, x.corrige, x.regle
    FROM #ctl c
    JOIN dbo.stg_controles_refroidissement s ON s.id_stg = c.id_stg
    CROSS APPLY (VALUES
        (N'ref_controle',    s.ref_controle,    CAST(c.ref_controle AS NVARCHAR(100)),               N'Espaces et casse'),
        (N'code_salle',      s.code_salle,      CAST(c.code_salle AS NVARCHAR(100)),                 N'C1 - Espaces et casse du code salle'),
        (N'date_controle',   s.date_controle,   CAST(CONVERT(CHAR(10), c.date_controle, 23) AS NVARCHAR(100)), N'C2 - Date convertie du format JJ MM AAAA'),
        (N'technicien',      s.technicien,      CAST(c.technicien AS NVARCHAR(100)),                 N'Espaces'),
        (N'statut_controle', s.statut_controle, CAST(c.statut_controle AS NVARCHAR(100)),            N'C3 - Espaces et casse du statut')
    ) x (champ, brut, corrige, regle)
    WHERE c.motif_rejet IS NULL AND c.motif_quarantaine IS NULL
      AND CONCAT(N'|', x.brut, N'|') COLLATE Latin1_General_BIN2
       <> CONCAT(N'|', x.corrige, N'|') COLLATE Latin1_General_BIN2;

    /* 3.6 Aiguillage des lignes */
    INSERT dbo.ods_rejets (id_stg, ref_controle, motif)
    SELECT id_stg, ref_controle, motif_rejet FROM #ctl WHERE motif_rejet IS NOT NULL;
    SET @rej = @@ROWCOUNT;

    INSERT dbo.ods_quarantaine (id_stg, ref_controle, code_salle, date_controle, technicien,
                                temperature_ambiante, humidite, energie_froid, statut_controle, motif)
    SELECT s.id_stg, s.ref_controle, s.code_salle, s.date_controle, s.technicien,
           s.temperature_ambiante, s.humidite, s.energie_froid, s.statut_controle, c.motif_quarantaine
    FROM #ctl c
    JOIN dbo.stg_controles_refroidissement s ON s.id_stg = c.id_stg
    WHERE c.motif_rejet IS NULL AND c.motif_quarantaine IS NOT NULL;
    SET @quar = @@ROWCOUNT;

    INSERT dbo.ods_controles_refroidissement
          (id_stg, ref_controle, code_salle, date_controle, technicien, temperature_ambiante_c,
           humidite_pct, energie_froid_kwh, statut_controle, est_corrige)
    SELECT c.id_stg, c.ref_controle, c.code_salle, c.date_controle, c.technicien, c.temperature_ambiante_c,
           c.humidite_pct, c.energie_froid_kwh, c.statut_controle,
           CASE WHEN EXISTS (SELECT 1 FROM dbo.ods_corrections k WHERE k.id_stg = c.id_stg) THEN 1 ELSE 0 END
    FROM #ctl c
    WHERE c.motif_rejet IS NULL AND c.motif_quarantaine IS NULL;
    SET @ok = @@ROWCOUNT;

    SELECT @corr = COUNT(*) FROM dbo.ods_controles_refroidissement WHERE est_corrige = 1;

    IF @lus <> @ok + @quar + @rej
        THROW 50002, N'Bilan qualite incoherent : lus <> valides + quarantaine + rejets.', 1;

    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, nb_corriges, nb_quarantaine, nb_rejetes, statut)
    VALUES (@id_execution, N'3-Qualite CSV', N'ods_controles_refroidissement', @lus, @ok, @corr, @quar, @rej, N'OK');
END;
GO

/* =====================================================================
   ETAPE 4 - DIMENSIONS (mise a jour + ajout : les cles _sk restent stables)
   ===================================================================== */
CREATE OR ALTER PROCEDURE dbo.usp_4_charger_dimensions @id_execution INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @lus INT, @maj INT, @ins INT;

    /* DIM_DATE : 01/01/2026 -> 30/06/2026. 19000101 etait un lundi,
       donc DATEDIFF % 7 = 0 pour un lundi (independant de la langue). */
    WITH chiffres AS (
        SELECT v.n FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) v(n)
    ),
    jours AS (
        SELECT DATEADD(DAY, c.n * 100 + d.n * 10 + u.n, CAST('20260101' AS DATE)) AS dt
        FROM chiffres u CROSS JOIN chiffres d CROSS JOIN chiffres c
        WHERE c.n * 100 + d.n * 10 + u.n <= 180
    )
    INSERT BI06_DW.dbo.DIM_DATE (date_sk, date_complete, jour, nom_jour, est_weekend, semaine_iso,
                                 mois, nom_mois, trimestre, annee)
    SELECT YEAR(j.dt) * 10000 + MONTH(j.dt) * 100 + DAY(j.dt),
           j.dt,
           DAY(j.dt),
           CHOOSE(DATEDIFF(DAY, '19000101', j.dt) % 7 + 1,
                  N'Lundi', N'Mardi', N'Mercredi', N'Jeudi', N'Vendredi', N'Samedi', N'Dimanche'),
           CASE WHEN DATEDIFF(DAY, '19000101', j.dt) % 7 >= 5 THEN 1 ELSE 0 END,
           DATEPART(ISO_WEEK, j.dt),
           MONTH(j.dt),
           CHOOSE(MONTH(j.dt), N'Janvier', N'F' + NCHAR(233) + N'vrier', N'Mars', N'Avril', N'Mai', N'Juin'),
           DATEPART(QUARTER, j.dt),
           YEAR(j.dt)
    FROM jours j
    WHERE NOT EXISTS (SELECT 1 FROM BI06_DW.dbo.DIM_DATE d WHERE d.date_complete = j.dt);
    SET @ins = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut, message)
    VALUES (@id_execution, N'4-Dimensions', N'DIM_DATE', 181, @ins, N'OK', N'Nouvelles lignes seulement');

    /* DIM_SALLE = SALLE + SITE */
    SELECT @lus = COUNT(*) FROM dbo.stg_SALLE;
    UPDATE d
    SET nom_salle = s.nom, etage = s.etage, surface_m2 = s.surface_m2,
        type_refroidissement = s.type_refroidissement, date_mise_service = s.date_mise_service,
        id_site = si.id_site, nom_site = si.nom, ville = si.ville, date_chargement = SYSDATETIME()
    FROM BI06_DW.dbo.DIM_SALLE d
    JOIN dbo.stg_SALLE s ON s.code_salle = d.code_salle
    JOIN dbo.stg_SITE si ON si.id_site = s.id_site;
    SET @maj = @@ROWCOUNT;
    INSERT BI06_DW.dbo.DIM_SALLE (code_salle, nom_salle, etage, surface_m2, type_refroidissement,
                                  date_mise_service, id_site, nom_site, ville)
    SELECT s.code_salle, s.nom, s.etage, s.surface_m2, s.type_refroidissement,
           s.date_mise_service, si.id_site, si.nom, si.ville
    FROM dbo.stg_SALLE s
    JOIN dbo.stg_SITE si ON si.id_site = s.id_site
    WHERE NOT EXISTS (SELECT 1 FROM BI06_DW.dbo.DIM_SALLE d WHERE d.code_salle = s.code_salle)
    ORDER BY s.code_salle;
    SET @ins = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut, message)
    VALUES (@id_execution, N'4-Dimensions', N'DIM_SALLE', @lus, @ins, N'OK', CONCAT(@maj, N' lignes mises a jour'));

    /* DIM_SERVEUR = SERVEUR + BAIE */
    SELECT @lus = COUNT(*) FROM dbo.stg_SERVEUR;
    UPDATE d
    SET hostname = s.hostname, modele = s.modele, role_serveur = s.role_serveur, nb_coeurs = s.nb_coeurs,
        puissance_nominale_w = s.puissance_nominale_w, date_installation = s.date_installation,
        date_hors_service = s.date_hors_service, statut = s.statut, id_baie = b.id_baie,
        numero_baie = b.numero_baie, capacite_u = b.capacite_u, puissance_max_kw = b.puissance_max_kw,
        code_salle = b.code_salle, date_chargement = SYSDATETIME()
    FROM BI06_DW.dbo.DIM_SERVEUR d
    JOIN dbo.stg_SERVEUR s ON s.id_serveur = d.id_serveur
    JOIN dbo.stg_BAIE b    ON b.id_baie = s.id_baie;
    SET @maj = @@ROWCOUNT;
    INSERT BI06_DW.dbo.DIM_SERVEUR (id_serveur, hostname, modele, role_serveur, nb_coeurs, puissance_nominale_w,
                                    date_installation, date_hors_service, statut, id_baie, numero_baie,
                                    capacite_u, puissance_max_kw, code_salle)
    SELECT s.id_serveur, s.hostname, s.modele, s.role_serveur, s.nb_coeurs, s.puissance_nominale_w,
           s.date_installation, s.date_hors_service, s.statut, b.id_baie, b.numero_baie,
           b.capacite_u, b.puissance_max_kw, b.code_salle
    FROM dbo.stg_SERVEUR s
    JOIN dbo.stg_BAIE b ON b.id_baie = s.id_baie
    WHERE NOT EXISTS (SELECT 1 FROM BI06_DW.dbo.DIM_SERVEUR d WHERE d.id_serveur = s.id_serveur)
    ORDER BY s.id_serveur;
    SET @ins = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut, message)
    VALUES (@id_execution, N'4-Dimensions', N'DIM_SERVEUR', @lus, @ins, N'OK', CONCAT(@maj, N' lignes mises a jour'));

    /* DIM_TECHNICIEN = techniciens distincts des controles valides */
    SELECT @lus = COUNT(DISTINCT technicien) FROM dbo.ods_controles_refroidissement;
    INSERT BI06_DW.dbo.DIM_TECHNICIEN (nom_technicien)
    SELECT DISTINCT o.technicien
    FROM dbo.ods_controles_refroidissement o
    WHERE NOT EXISTS (SELECT 1 FROM BI06_DW.dbo.DIM_TECHNICIEN d WHERE d.nom_technicien = o.technicien);
    SET @ins = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut, message)
    VALUES (@id_execution, N'4-Dimensions', N'DIM_TECHNICIEN', @lus, @ins, N'OK', N'Nouvelles lignes seulement');
END;
GO

/* =====================================================================
   ETAPE 5 - FAITS (vides puis recharges : aucun double comptage possible)
   ===================================================================== */
CREATE OR ALTER PROCEDURE dbo.usp_5_charger_faits @id_execution INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @lus INT, @ins INT;

    TRUNCATE TABLE BI06_DW.dbo.FAIT_RELEVE_JOUR;
    TRUNCATE TABLE BI06_DW.dbo.FAIT_CONTROLE_FROID;

    /* Grain : 1 ligne par jour x serveur */
    SELECT @lus = COUNT(*) FROM dbo.stg_RELEVE;
    INSERT BI06_DW.dbo.FAIT_RELEVE_JOUR
          (date_sk, serveur_sk, salle_sk, nb_releves,
           charge_cpu_moy_pct, charge_cpu_max_pct, charge_cpu_min_pct,
           temperature_moy_c, temperature_max_c, temperature_min_c,
           consommation_moy_w, consommation_max_w, consommation_totale_w)
    SELECT dd.date_sk, ds.serveur_sk, sa.salle_sk, a.nb,
           a.cpu_moy, a.cpu_max, a.cpu_min, a.t_moy, a.t_max, a.t_min, a.w_moy, a.w_max, a.w_tot
    FROM (
        SELECT id_serveur, CAST(horodatage AS DATE) AS jour, COUNT(*) AS nb,
               AVG(charge_cpu_pct) AS cpu_moy, MAX(charge_cpu_pct) AS cpu_max, MIN(charge_cpu_pct) AS cpu_min,
               AVG(temperature_c)  AS t_moy,   MAX(temperature_c)  AS t_max,   MIN(temperature_c)  AS t_min,
               AVG(consommation_w) AS w_moy,   MAX(consommation_w) AS w_max,   SUM(consommation_w) AS w_tot
        FROM dbo.stg_RELEVE
        GROUP BY id_serveur, CAST(horodatage AS DATE)
    ) a
    JOIN BI06_DW.dbo.DIM_DATE    dd ON dd.date_complete = a.jour
    JOIN BI06_DW.dbo.DIM_SERVEUR ds ON ds.id_serveur    = a.id_serveur
    JOIN BI06_DW.dbo.DIM_SALLE   sa ON sa.code_salle    = ds.code_salle;
    SET @ins = @@ROWCOUNT;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut, message)
    VALUES (@id_execution, N'5-Faits', N'FAIT_RELEVE_JOUR', @lus, @ins, N'OK', N'Releves agreges par jour et serveur');

    /* Grain : 1 ligne par controle valide */
    SELECT @lus = COUNT(*) FROM dbo.ods_controles_refroidissement;
    INSERT BI06_DW.dbo.FAIT_CONTROLE_FROID
          (ref_controle, date_sk, salle_sk, technicien_sk, temperature_ambiante_c,
           humidite_pct, energie_froid_kwh, statut_controle)
    SELECT o.ref_controle, dd.date_sk, sa.salle_sk, t.technicien_sk, o.temperature_ambiante_c,
           o.humidite_pct, o.energie_froid_kwh, o.statut_controle
    FROM dbo.ods_controles_refroidissement o
    JOIN BI06_DW.dbo.DIM_DATE       dd ON dd.date_complete = o.date_controle
    JOIN BI06_DW.dbo.DIM_SALLE      sa ON sa.code_salle    = o.code_salle
    JOIN BI06_DW.dbo.DIM_TECHNICIEN t  ON t.nom_technicien = o.technicien
    ORDER BY o.id_stg;
    SET @ins = @@ROWCOUNT;
    IF @ins <> @lus
        THROW 50003, N'Des controles valides n''ont pas trouve leur dimension.', 1;
    INSERT dbo.etl_journal (id_execution, etape, cible, nb_lus, nb_charges, statut)
    VALUES (@id_execution, N'5-Faits', N'FAIT_CONTROLE_FROID', @lus, @ins, N'OK');
END;
GO

/* =====================================================================
   PROCEDURE PRINCIPALE : tout ou rien (transaction) + journal d'erreur
   ===================================================================== */
CREATE OR ALTER PROCEDURE dbo.usp_ETL_complet @chemin_csv NVARCHAR(400)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @id INT, @msg NVARCHAR(2000);
    SELECT @id = ISNULL(MAX(id_execution), 0) + 1 FROM dbo.etl_journal;

    BEGIN TRY
        BEGIN TRANSACTION;
        EXEC dbo.usp_1_extraire_oltp      @id_execution = @id;
        EXEC dbo.usp_2_extraire_csv       @id_execution = @id, @chemin_csv = @chemin_csv;
        EXEC dbo.usp_3_qualite_csv        @id_execution = @id;
        EXEC dbo.usp_4_charger_dimensions @id_execution = @id;
        EXEC dbo.usp_5_charger_faits      @id_execution = @id;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        SET @msg = LEFT(ERROR_MESSAGE(), 2000);
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        INSERT dbo.etl_journal (id_execution, etape, cible, statut, message)
        VALUES (@id, N'ETL complet', N'(annule)', N'ERREUR', @msg);
        THROW;
    END CATCH;

    SELECT * FROM dbo.etl_journal WHERE id_execution = @id ORDER BY id_journal;
END;
GO
PRINT 'Procedures ETL creees.';
