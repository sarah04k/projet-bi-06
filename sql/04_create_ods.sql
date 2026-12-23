/* =====================================================================
   Projet  : BI06 - Data Warehouse Data Center
   Script  : 04_create_ods.sql
   Objet   : Creation de la zone de preparation BI06_ODS (staging + qualite
             + journal) et ajout de l'energie en kWh dans l'entrepot
   Prerequis : 01, 02 et 03 executes
   Rejouable : oui (le journal ETL est conserve d'une execution a l'autre)
   ===================================================================== */
IF DB_ID(N'BI06_ODS') IS NULL
    CREATE DATABASE BI06_ODS;
GO
ALTER DATABASE BI06_ODS SET RECOVERY SIMPLE;
GO
USE BI06_ODS;
GO

DROP VIEW  IF EXISTS dbo.v_import_controles;
DROP TABLE IF EXISTS dbo.stg_SITE;
DROP TABLE IF EXISTS dbo.stg_SALLE;
DROP TABLE IF EXISTS dbo.stg_BAIE;
DROP TABLE IF EXISTS dbo.stg_SERVEUR;
DROP TABLE IF EXISTS dbo.stg_RELEVE;
DROP TABLE IF EXISTS dbo.stg_controles_refroidissement;
DROP TABLE IF EXISTS dbo.ods_controles_refroidissement;
DROP TABLE IF EXISTS dbo.ods_corrections;
DROP TABLE IF EXISTS dbo.ods_quarantaine;
DROP TABLE IF EXISTS dbo.ods_rejets;
GO

/* ---------- 1. STAGING de la source 1 (copie de l'OLTP) ---------- */
CREATE TABLE dbo.stg_SITE (
    id_site INT NULL, nom NVARCHAR(60) NULL, ville NVARCHAR(60) NULL
);
CREATE TABLE dbo.stg_SALLE (
    code_salle CHAR(7) NULL, nom NVARCHAR(80) NULL, id_site INT NULL, etage SMALLINT NULL,
    surface_m2 DECIMAL(7,2) NULL, type_refroidissement NVARCHAR(30) NULL, date_mise_service DATE NULL
);
CREATE TABLE dbo.stg_BAIE (
    id_baie INT NULL, code_salle CHAR(7) NULL, numero_baie TINYINT NULL,
    capacite_u TINYINT NULL, puissance_max_kw DECIMAL(5,2) NULL
);
CREATE TABLE dbo.stg_SERVEUR (
    id_serveur INT NULL, id_baie INT NULL, hostname VARCHAR(30) NULL, modele NVARCHAR(50) NULL,
    role_serveur NVARCHAR(30) NULL, nb_coeurs SMALLINT NULL, puissance_nominale_w SMALLINT NULL,
    date_installation DATE NULL, date_hors_service DATE NULL, statut NVARCHAR(20) NULL
);
CREATE TABLE dbo.stg_RELEVE (
    id_releve BIGINT NULL, id_serveur INT NULL, horodatage DATETIME2(0) NULL,
    charge_cpu_pct DECIMAL(5,2) NULL, temperature_c DECIMAL(5,2) NULL, consommation_w DECIMAL(8,2) NULL
);
GO

/* ---------- 2. STAGING de la source 2 (CSV brut) ----------
   Tout est en texte : aucune valeur du CSV n'est perdue ni modifiee ici.  */
CREATE TABLE dbo.stg_controles_refroidissement (
    id_stg               INT IDENTITY(1,1) NOT NULL PRIMARY KEY,  -- ordre du fichier
    ref_controle         NVARCHAR(100) NULL,
    code_salle           NVARCHAR(100) NULL,
    date_controle        NVARCHAR(100) NULL,
    technicien           NVARCHAR(100) NULL,
    temperature_ambiante NVARCHAR(100) NULL,
    humidite             NVARCHAR(100) NULL,
    energie_froid        NVARCHAR(100) NULL,
    statut_controle      NVARCHAR(100) NULL
);
GO
-- Vue sans id_stg : BULK INSERT exige autant de colonnes que le fichier
CREATE VIEW dbo.v_import_controles AS
SELECT ref_controle, code_salle, date_controle, technicien,
       temperature_ambiante, humidite, energie_froid, statut_controle
FROM dbo.stg_controles_refroidissement;
GO

/* ---------- 3. ODS : controles nettoyes, types et valides ---------- */
CREATE TABLE dbo.ods_controles_refroidissement (
    id_stg                 INT           NOT NULL,
    ref_controle           VARCHAR(15)   NOT NULL,
    code_salle             CHAR(7)       NOT NULL,
    date_controle          DATE          NOT NULL,
    technicien             NVARCHAR(50)  NOT NULL,
    temperature_ambiante_c DECIMAL(5,2)  NOT NULL,
    humidite_pct           DECIMAL(5,2)  NOT NULL,
    energie_froid_kwh      DECIMAL(10,2) NOT NULL,
    statut_controle        NVARCHAR(20)  NOT NULL,
    est_corrige            BIT           NOT NULL,
    CONSTRAINT PK_ods_controles PRIMARY KEY (ref_controle)
);

/* ---------- 4. Tracabilite de la qualite ---------- */
CREATE TABLE dbo.ods_corrections (
    id_correction   INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    id_stg          INT           NOT NULL,
    ref_controle    NVARCHAR(100) NULL,
    champ           NVARCHAR(30)  NOT NULL,
    valeur_brute    NVARCHAR(100) NULL,
    valeur_corrigee NVARCHAR(100) NULL,
    regle           NVARCHAR(200) NOT NULL
);
CREATE TABLE dbo.ods_quarantaine (
    id_stg               INT           NOT NULL PRIMARY KEY,
    ref_controle         NVARCHAR(100) NULL,
    code_salle           NVARCHAR(100) NULL,
    date_controle        NVARCHAR(100) NULL,
    technicien           NVARCHAR(100) NULL,
    temperature_ambiante NVARCHAR(100) NULL,
    humidite             NVARCHAR(100) NULL,
    energie_froid        NVARCHAR(100) NULL,
    statut_controle      NVARCHAR(100) NULL,
    motif                NVARCHAR(200) NOT NULL
);
CREATE TABLE dbo.ods_rejets (
    id_stg       INT           NOT NULL PRIMARY KEY,
    ref_controle NVARCHAR(100) NULL,
    motif        NVARCHAR(200) NOT NULL
);
GO

/* ---------- 5. Journal ETL (jamais supprime) ---------- */
IF OBJECT_ID(N'dbo.etl_journal', N'U') IS NULL
CREATE TABLE dbo.etl_journal (
    id_journal     INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    id_execution   INT           NOT NULL,
    etape          NVARCHAR(60)  NOT NULL,
    cible          NVARCHAR(80)  NOT NULL,
    nb_lus         INT           NULL,
    nb_charges     INT           NULL,
    nb_corriges    INT           NULL,
    nb_quarantaine INT           NULL,
    nb_rejetes     INT           NULL,
    statut         NVARCHAR(10)  NOT NULL,     -- OK / ERREUR
    message        NVARCHAR(2000) NULL,
    horodatage     DATETIME2(0)  NOT NULL DEFAULT SYSDATETIME()
);
GO

/* ---------- 6. Complement de l'entrepot : energie en kWh ----------
   Un releve = puissance moyenne (W) sur 4 h.
   Energie du jour (kWh) = somme des W x 4 h / 1000.
   Colonne calculee : toujours coherente avec consommation_totale_w.      */
USE BI06_DW;
GO
IF COL_LENGTH(N'dbo.FAIT_RELEVE_JOUR', N'energie_kwh') IS NULL
    ALTER TABLE dbo.FAIT_RELEVE_JOUR
    ADD energie_kwh AS CAST(consommation_totale_w * 4.0 / 1000.0 AS DECIMAL(14,3));
GO
PRINT 'BI06_ODS cree ; colonne energie_kwh presente dans FAIT_RELEVE_JOUR.';
