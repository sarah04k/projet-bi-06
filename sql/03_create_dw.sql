/* =====================================================================
   Projet  : BI06 - Data Warehouse Data Center
   Script  : 03_create_dw.sql
   Objet   : Creation de la base BI06_DW (4 dimensions + 2 tables de faits)
   Schema  : Constellation (2 faits partageant DIM_DATE et DIM_SALLE)
   ===================================================================== */

-- 1. Creation de la base BI06_DW si elle n'existe pas
IF DB_ID(N'BI06_DW') IS NULL
BEGIN
    CREATE DATABASE BI06_DW;
END;
GO

USE BI06_DW;
GO

-- 2. Reinitialisation propre (ordre inverse des cles etrangeres)
DROP TABLE IF EXISTS dbo.FAIT_CONTROLE_FROID;
DROP TABLE IF EXISTS dbo.FAIT_RELEVE_JOUR;
DROP TABLE IF EXISTS dbo.DIM_TECHNICIEN;
DROP TABLE IF EXISTS dbo.DIM_SERVEUR;
DROP TABLE IF EXISTS dbo.DIM_SALLE;
DROP TABLE IF EXISTS dbo.DIM_DATE;
GO

/* =====================================================================
   DIMENSIONS
   ===================================================================== */

-- DIM_DATE : 1 ligne par jour (cle intelligente AAAAMMJJ)
-- Plage confirmee : 2026-01-01 au 2026-06-30 (181 jours)
CREATE TABLE dbo.DIM_DATE (
    date_sk        INT           NOT NULL,      -- ex. 20260101
    date_complete  DATE          NOT NULL,
    jour           TINYINT       NOT NULL,      -- 1..31
    nom_jour       NVARCHAR(15)  NOT NULL,      -- Lundi..Dimanche
    est_weekend    BIT           NOT NULL,      -- 1 = Samedi/Dimanche
    semaine_iso    TINYINT       NOT NULL,      -- 1..53
    mois           TINYINT       NOT NULL,      -- 1..12
    nom_mois       NVARCHAR(15)  NOT NULL,      -- Janvier..Decembre
    trimestre      TINYINT       NOT NULL,      -- 1..4
    annee          SMALLINT      NOT NULL,      -- 2026
    CONSTRAINT PK_DIM_DATE PRIMARY KEY CLUSTERED (date_sk),
    CONSTRAINT UQ_DIM_DATE_complete UNIQUE (date_complete),
    CONSTRAINT CK_DIM_DATE_jour CHECK (jour BETWEEN 1 AND 31),
    CONSTRAINT CK_DIM_DATE_mois CHECK (mois BETWEEN 1 AND 12),
    CONSTRAINT CK_DIM_DATE_trimestre CHECK (trimestre BETWEEN 1 AND 4)
);
GO

-- DIM_SALLE : denormalisation de stg_SALLE + stg_SITE (60 lignes)
CREATE TABLE dbo.DIM_SALLE (
    salle_sk              INT            IDENTITY(1,1) NOT NULL,
    code_salle            CHAR(7)        NOT NULL,   -- stg_SALLE.code_salle
    nom_salle             NVARCHAR(80)   NOT NULL,   -- stg_SALLE.nom
    etage                 SMALLINT       NOT NULL,   -- stg_SALLE.etage
    surface_m2            DECIMAL(10,2)  NOT NULL,   -- stg_SALLE.surface_m2
    type_refroidissement  NVARCHAR(30)   NOT NULL,   -- stg_SALLE.type_refroidissement
    date_mise_service     DATE           NOT NULL,   -- stg_SALLE.date_mise_service
    id_site               INT            NOT NULL,   -- stg_SITE.id_site
    nom_site              NVARCHAR(60)   NOT NULL,   -- stg_SITE.nom
    ville                 NVARCHAR(60)   NOT NULL,   -- stg_SITE.ville
    date_chargement       DATETIME2(0)   NOT NULL CONSTRAINT DF_DIM_SALLE_dt DEFAULT SYSDATETIME(),
    CONSTRAINT PK_DIM_SALLE PRIMARY KEY CLUSTERED (salle_sk),
    CONSTRAINT UQ_DIM_SALLE_code UNIQUE (code_salle)
);
GO

-- DIM_SERVEUR : denormalisation de stg_SERVEUR + stg_BAIE (720 lignes)
CREATE TABLE dbo.DIM_SERVEUR (
    serveur_sk            INT            IDENTITY(1,1) NOT NULL,
    id_serveur            INT            NOT NULL,   -- stg_SERVEUR.id_serveur
    hostname              VARCHAR(30)    NOT NULL,   -- stg_SERVEUR.hostname
    modele                NVARCHAR(50)   NOT NULL,   -- stg_SERVEUR.modele
    role_serveur          NVARCHAR(30)   NOT NULL,   -- stg_SERVEUR.role_serveur
    nb_coeurs             SMALLINT       NOT NULL,   -- stg_SERVEUR.nb_coeurs
    puissance_nominale_w  SMALLINT       NOT NULL,   -- stg_SERVEUR.puissance_nominale_w
    date_installation     DATE           NOT NULL,   -- stg_SERVEUR.date_installation
    date_hors_service     DATE           NULL,       -- stg_SERVEUR.date_hors_service
    statut                NVARCHAR(20)   NOT NULL,   -- stg_SERVEUR.statut
    id_baie               INT            NOT NULL,   -- stg_BAIE.id_baie
    numero_baie           TINYINT        NOT NULL,   -- stg_BAIE.numero_baie
    capacite_u            TINYINT        NOT NULL,   -- stg_BAIE.capacite_u
    puissance_max_kw      DECIMAL(10,2)  NOT NULL,   -- stg_BAIE.puissance_max_kw
    code_salle            CHAR(7)        NOT NULL,   -- stg_BAIE.code_salle
    date_chargement       DATETIME2(0)   NOT NULL CONSTRAINT DF_DIM_SERVEUR_dt DEFAULT SYSDATETIME(),
    CONSTRAINT PK_DIM_SERVEUR PRIMARY KEY CLUSTERED (serveur_sk),
    CONSTRAINT UQ_DIM_SERVEUR_id UNIQUE (id_serveur)
);
GO

-- DIM_TECHNICIEN : techniciens distincts de ods_controles_refroidissement
CREATE TABLE dbo.DIM_TECHNICIEN (
    technicien_sk    INT           IDENTITY(1,1) NOT NULL,
    nom_technicien   NVARCHAR(50)  NOT NULL,         -- ods_controles_refroidissement.technicien
    date_chargement  DATETIME2(0)  NOT NULL CONSTRAINT DF_DIM_TECH_dt DEFAULT SYSDATETIME(),
    CONSTRAINT PK_DIM_TECHNICIEN PRIMARY KEY CLUSTERED (technicien_sk),
    CONSTRAINT UQ_DIM_TECHNICIEN_nom UNIQUE (nom_technicien)
);
GO

/* =====================================================================
   TABLES DE FAITS
   ===================================================================== */

-- FAIT_RELEVE_JOUR : grain = 1 ligne par (jour x serveur)
-- Source : agregation journaliere de BI06_ODS.dbo.stg_RELEVE (760 644 lignes)
CREATE TABLE dbo.FAIT_RELEVE_JOUR (
    date_sk                INT            NOT NULL,
    serveur_sk             INT            NOT NULL,
    salle_sk               INT            NOT NULL,
    nb_releves             INT            NOT NULL,
    charge_cpu_moy_pct     DECIMAL(5,2)   NOT NULL,
    charge_cpu_max_pct     DECIMAL(5,2)   NOT NULL,
    charge_cpu_min_pct     DECIMAL(5,2)   NOT NULL,
    temperature_moy_c      DECIMAL(5,2)   NOT NULL,
    temperature_max_c      DECIMAL(5,2)   NOT NULL,
    temperature_min_c      DECIMAL(5,2)   NOT NULL,
    consommation_moy_w     DECIMAL(10,2)  NOT NULL,
    consommation_max_w     DECIMAL(10,2)  NOT NULL,
    consommation_totale_w  DECIMAL(14,2)  NOT NULL,
    date_chargement        DATETIME2(0)   NOT NULL CONSTRAINT DF_FAIT_REL_dt DEFAULT SYSDATETIME(),
    CONSTRAINT PK_FAIT_RELEVE_JOUR PRIMARY KEY CLUSTERED (date_sk, serveur_sk),
    CONSTRAINT FK_FAIT_REL_DATE    FOREIGN KEY (date_sk)    REFERENCES dbo.DIM_DATE(date_sk),
    CONSTRAINT FK_FAIT_REL_SERVEUR FOREIGN KEY (serveur_sk) REFERENCES dbo.DIM_SERVEUR(serveur_sk),
    CONSTRAINT FK_FAIT_REL_SALLE   FOREIGN KEY (salle_sk)   REFERENCES dbo.DIM_SALLE(salle_sk),
    CONSTRAINT CK_FAIT_REL_nb      CHECK (nb_releves > 0),
    CONSTRAINT CK_FAIT_REL_cpu     CHECK (charge_cpu_moy_pct BETWEEN 0 AND 100
                                      AND charge_cpu_min_pct BETWEEN 0 AND 100
                                      AND charge_cpu_max_pct BETWEEN 0 AND 100),
    CONSTRAINT CK_FAIT_REL_temp    CHECK (temperature_moy_c BETWEEN 10 AND 110
                                      AND temperature_min_c BETWEEN 10 AND 110
                                      AND temperature_max_c BETWEEN 10 AND 110),
    CONSTRAINT CK_FAIT_REL_conso   CHECK (consommation_moy_w >= 0
                                      AND consommation_max_w >= 0
                                      AND consommation_totale_w >= 0)
);
GO

CREATE INDEX IX_FAIT_RELEVE_JOUR_serveur ON dbo.FAIT_RELEVE_JOUR (serveur_sk);
CREATE INDEX IX_FAIT_RELEVE_JOUR_salle   ON dbo.FAIT_RELEVE_JOUR (salle_sk);
GO

-- FAIT_CONTROLE_FROID : grain = 1 ligne par controle valide
-- Source : BI06_ODS.dbo.ods_controles_refroidissement (95 lignes)
CREATE TABLE dbo.FAIT_CONTROLE_FROID (
    controle_sk            INT            IDENTITY(1,1) NOT NULL,
    ref_controle           VARCHAR(15)    NOT NULL, -- dimension degeneree
    date_sk                INT            NOT NULL,
    salle_sk               INT            NOT NULL,
    technicien_sk          INT            NOT NULL,
    temperature_ambiante_c DECIMAL(5,2)   NOT NULL,
    humidite_pct           DECIMAL(5,2)   NOT NULL,
    energie_froid_kwh      DECIMAL(10,2)  NOT NULL,
    statut_controle        NVARCHAR(20)   NOT NULL,
    nb_controles           TINYINT        NOT NULL CONSTRAINT DF_FAIT_CF_nb DEFAULT 1,
    date_chargement        DATETIME2(0)   NOT NULL CONSTRAINT DF_FAIT_CF_dt DEFAULT SYSDATETIME(),
    CONSTRAINT PK_FAIT_CONTROLE_FROID PRIMARY KEY CLUSTERED (controle_sk),
    CONSTRAINT UQ_FAIT_CONTROLE_FROID_ref UNIQUE (ref_controle),
    CONSTRAINT FK_FAIT_CF_DATE  FOREIGN KEY (date_sk)       REFERENCES dbo.DIM_DATE(date_sk),
    CONSTRAINT FK_FAIT_CF_SALLE FOREIGN KEY (salle_sk)      REFERENCES dbo.DIM_SALLE(salle_sk),
    CONSTRAINT FK_FAIT_CF_TECH  FOREIGN KEY (technicien_sk) REFERENCES dbo.DIM_TECHNICIEN(technicien_sk),
    CONSTRAINT CK_FAIT_CF_temp  CHECK (temperature_ambiante_c BETWEEN 0 AND 50),
    CONSTRAINT CK_FAIT_CF_hum   CHECK (humidite_pct BETWEEN 0 AND 100),
    CONSTRAINT CK_FAIT_CF_en    CHECK (energie_froid_kwh >= 0)
);
GO

CREATE INDEX IX_FAIT_CONTROLE_FROID_date  ON dbo.FAIT_CONTROLE_FROID (date_sk);
CREATE INDEX IX_FAIT_CONTROLE_FROID_salle ON dbo.FAIT_CONTROLE_FROID (salle_sk);
CREATE INDEX IX_FAIT_CONTROLE_FROID_tech  ON dbo.FAIT_CONTROLE_FROID (technicien_sk);
GO
