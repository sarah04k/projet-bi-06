/* =====================================================================
   PROJET BI 06 - Data Center
   Script 01 : creation de la base OLTP (SQL Server 2016+)
   A executer dans SSMS. Rejouable : supprime et recree les tables.
   ===================================================================== */
IF DB_ID('BI06_OLTP') IS NULL
    CREATE DATABASE BI06_OLTP;
GO
USE BI06_OLTP;
GO

-- Suppression dans l'ordre inverse des dependances (script rejouable)
DROP TABLE IF EXISTS dbo.RELEVE;
DROP TABLE IF EXISTS dbo.SERVEUR;
DROP TABLE IF EXISTS dbo.BAIE;
DROP TABLE IF EXISTS dbo.SALLE;
DROP TABLE IF EXISTS dbo.SITE;
GO

/* ---------- SITE ---------- */
CREATE TABLE dbo.SITE (
    id_site   INT           NOT NULL,
    nom       NVARCHAR(60)  NOT NULL,
    ville     NVARCHAR(60)  NOT NULL,
    CONSTRAINT PK_SITE PRIMARY KEY (id_site),
    CONSTRAINT UQ_SITE_nom UNIQUE (nom)
);

/* ---------- SALLE ----------
   code_salle = cle metier ET cle primaire : c'est elle qui sert au
   rapprochement avec le CSV (SAL-001 a SAL-060).                      */
CREATE TABLE dbo.SALLE (
    code_salle            CHAR(7)       NOT NULL,
    nom                   NVARCHAR(80)  NOT NULL,
    id_site               INT           NOT NULL,
    etage                 SMALLINT      NOT NULL,
    surface_m2            DECIMAL(7,2)  NOT NULL,
    type_refroidissement  NVARCHAR(30)  NOT NULL,
    date_mise_service     DATE          NOT NULL,
    CONSTRAINT PK_SALLE PRIMARY KEY (code_salle),
    CONSTRAINT FK_SALLE_SITE FOREIGN KEY (id_site) REFERENCES dbo.SITE(id_site),
    CONSTRAINT CK_SALLE_code CHECK (code_salle LIKE 'SAL-[0-9][0-9][0-9]'),
    CONSTRAINT CK_SALLE_surface CHECK (surface_m2 > 0),
    CONSTRAINT CK_SALLE_refroid CHECK (type_refroidissement IN
        (N'Air', N'Free cooling', N'Eau glacee', N'In-row'))
);

/* ---------- BAIE ---------- */
CREATE TABLE dbo.BAIE (
    id_baie           INT           NOT NULL,
    code_salle        CHAR(7)       NOT NULL,
    numero_baie       TINYINT       NOT NULL,
    capacite_u        TINYINT       NOT NULL,
    puissance_max_kw  DECIMAL(5,2)  NOT NULL,
    CONSTRAINT PK_BAIE PRIMARY KEY (id_baie),
    CONSTRAINT FK_BAIE_SALLE FOREIGN KEY (code_salle) REFERENCES dbo.SALLE(code_salle),
    CONSTRAINT UQ_BAIE_salle_num UNIQUE (code_salle, numero_baie),
    CONSTRAINT CK_BAIE_capacite CHECK (capacite_u BETWEEN 1 AND 60),
    CONSTRAINT CK_BAIE_puissance CHECK (puissance_max_kw > 0)
);

/* ---------- SERVEUR ---------- */
CREATE TABLE dbo.SERVEUR (
    id_serveur            INT           NOT NULL,
    id_baie               INT           NOT NULL,
    hostname              VARCHAR(30)   NOT NULL,
    modele                NVARCHAR(50)  NOT NULL,
    role_serveur          NVARCHAR(30)  NOT NULL,
    nb_coeurs             SMALLINT      NOT NULL,
    puissance_nominale_w  SMALLINT      NOT NULL,
    date_installation     DATE          NOT NULL,
    date_hors_service     DATE          NULL,
    statut                NVARCHAR(20)  NOT NULL,
    CONSTRAINT PK_SERVEUR PRIMARY KEY (id_serveur),
    CONSTRAINT FK_SERVEUR_BAIE FOREIGN KEY (id_baie) REFERENCES dbo.BAIE(id_baie),
    CONSTRAINT UQ_SERVEUR_hostname UNIQUE (hostname),
    CONSTRAINT CK_SERVEUR_role CHECK (role_serveur IN
        (N'Web', N'Base de donnees', N'Calcul', N'Stockage', N'Sauvegarde')),
    CONSTRAINT CK_SERVEUR_statut CHECK (statut IN (N'Actif', N'Maintenance', N'Hors service')),
    CONSTRAINT CK_SERVEUR_coeurs CHECK (nb_coeurs > 0),
    CONSTRAINT CK_SERVEUR_pnom CHECK (puissance_nominale_w > 0),
    CONSTRAINT CK_SERVEUR_dates CHECK (date_hors_service IS NULL OR date_hors_service > date_installation),
    CONSTRAINT CK_SERVEUR_hs CHECK (
        (statut = N'Hors service' AND date_hors_service IS NOT NULL)
     OR (statut <> N'Hors service' AND date_hors_service IS NULL))
);

/* ---------- RELEVE ----------
   1 ligne = 1 mesure d'1 serveur a 1 horodatage.
   consommation_w = puissance moyenne en WATTS (pas des kWh).
   => l'ETL devra convertir en kWh : W x duree_en_heures / 1000.      */
CREATE TABLE dbo.RELEVE (
    id_releve       BIGINT IDENTITY(1,1) NOT NULL,
    id_serveur      INT           NOT NULL,
    horodatage      DATETIME2(0)  NOT NULL,
    charge_cpu_pct  DECIMAL(5,2)  NOT NULL,
    temperature_c   DECIMAL(5,2)  NOT NULL,
    consommation_w  DECIMAL(8,2)  NOT NULL,
    CONSTRAINT PK_RELEVE PRIMARY KEY (id_releve),
    CONSTRAINT FK_RELEVE_SERVEUR FOREIGN KEY (id_serveur) REFERENCES dbo.SERVEUR(id_serveur),
    CONSTRAINT UQ_RELEVE_serveur_ts UNIQUE (id_serveur, horodatage),
    CONSTRAINT CK_RELEVE_cpu  CHECK (charge_cpu_pct BETWEEN 0 AND 100),
    CONSTRAINT CK_RELEVE_temp CHECK (temperature_c BETWEEN 10 AND 110),
    CONSTRAINT CK_RELEVE_conso CHECK (consommation_w >= 0)
);
CREATE INDEX IX_RELEVE_horodatage ON dbo.RELEVE (horodatage) INCLUDE (id_serveur);
GO

PRINT 'OLTP cree : SITE, SALLE, BAIE, SERVEUR, RELEVE.';
