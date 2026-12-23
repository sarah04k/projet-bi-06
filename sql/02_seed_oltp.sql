/* =====================================================================
   PROJET BI 06 - Data Center
   Script 02 : alimentation de l'OLTP (donnees simulees jan-juin 2026)
   - 3 sites, 60 salles (SAL-001..SAL-060), 180 baies, 720 serveurs
   - 1 releve toutes les 4 h par serveur, du 01/01 au 30/06/2026
   - Deterministe (pas de NEWID/RAND) : meme resultat a chaque execution
   - Rejouable : vide les tables avant de les remplir
   ===================================================================== */
USE BI06_OLTP;
GO
SET NOCOUNT ON;

/* ---------- 0. Nettoyage (rejouabilite) ---------- */
TRUNCATE TABLE dbo.RELEVE;
DELETE FROM dbo.SERVEUR;
DELETE FROM dbo.BAIE;
DELETE FROM dbo.SALLE;
DELETE FROM dbo.SITE;

/* Table de nombres 1..2000 */
DROP TABLE IF EXISTS #nums;
SELECT TOP (2000) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n
INTO #nums
FROM sys.all_objects a CROSS JOIN sys.all_objects b;

/* ---------- 1. SITES ---------- */
INSERT dbo.SITE (id_site, nom, ville) VALUES
 (1, N'DC Alger',       N'Alger'),
 (2, N'DC Tizi Ouzou',  N'Tizi Ouzou'),
 (3, N'DC Oran',        N'Oran');

/* ---------- 2. SALLES : SAL-001 .. SAL-060 (20 par site) ---------- */
INSERT dbo.SALLE (code_salle, nom, id_site, etage, surface_m2, type_refroidissement, date_mise_service)
SELECT 'SAL-' + RIGHT('000' + CAST(n AS VARCHAR(3)), 3),
       N'Salle ' + CAST(n AS NVARCHAR(3)),
       ((n - 1) / 20) + 1,
       n % 3,
       40 + (n % 9) * 5,
       CASE n % 4 WHEN 0 THEN N'Air' WHEN 1 THEN N'Free cooling'
                  WHEN 2 THEN N'Eau glacee' ELSE N'In-row' END,
       DATEADD(DAY, -(365 + n * 10), CAST('20260101' AS DATE))
FROM #nums
WHERE n <= 60;

/* ---------- 3. BAIES : 3 par salle ---------- */
INSERT dbo.BAIE (id_baie, code_salle, numero_baie, capacite_u, puissance_max_kw)
SELECT (s.n - 1) * 3 + b.n,
       'SAL-' + RIGHT('000' + CAST(s.n AS VARCHAR(3)), 3),
       b.n,
       42,
       8 + b.n * 2
FROM #nums s CROSS JOIN #nums b
WHERE s.n <= 60 AND b.n <= 3;

/* ---------- 4. SERVEURS : 4 par baie ----------
   - sid % 25 = 0  : serveur "Hors service" (releves arretes en cours de periode)
   - sid % 30 = 7  : serveur installe en cours de periode (releves tardifs)
   - sid % 40 = 1  : serveur en "Maintenance" (continue a emettre)        */
;WITH base AS (
    SELECT ba.id_baie, (ba.id_baie - 1) * 4 + k.n AS sid
    FROM dbo.BAIE ba
    CROSS JOIN (SELECT n FROM #nums WHERE n <= 4) k
)
INSERT dbo.SERVEUR (id_serveur, id_baie, hostname, modele, role_serveur, nb_coeurs,
                    puissance_nominale_w, date_installation, date_hors_service, statut)
SELECT sid, id_baie,
       'SRV-' + RIGHT('0000' + CAST(sid AS VARCHAR(4)), 4),
       CASE sid % 3 WHEN 0 THEN N'Dell PowerEdge R750'
                    WHEN 1 THEN N'HPE ProLiant DL380'
                    ELSE N'Lenovo ThinkSystem SR650' END,
       CASE sid % 5 WHEN 0 THEN N'Web' WHEN 1 THEN N'Base de donnees'
                    WHEN 2 THEN N'Calcul' WHEN 3 THEN N'Stockage'
                    ELSE N'Sauvegarde' END,
       CASE sid % 4 WHEN 0 THEN 16 WHEN 1 THEN 24 WHEN 2 THEN 32 ELSE 48 END,
       300 + (sid % 6) * 80,
       CASE WHEN sid % 30 = 7
            THEN DATEADD(DAY, 20 + (sid % 90), CAST('20260101' AS DATE))
            ELSE DATEADD(DAY, -(100 + sid % 700), CAST('20260101' AS DATE)) END,
       CASE WHEN sid % 25 = 0
            THEN DATEADD(DAY, 75 + (sid % 60), CAST('20260101' AS DATE)) END,
       CASE WHEN sid % 25 = 0 THEN N'Hors service'
            WHEN sid % 40 = 1 THEN N'Maintenance'
            ELSE N'Actif' END
FROM base;

/* ---------- 5. RELEVES ----------
   Profils de salles (pour avoir des contrastes exploitables) :
     - Critiques      : charge elevee (~78 %) + temperature majoree (+6 C)
     - Sous-utilisees : charge faible (~22 %) + temperature minoree (-2 C)
     - Normales       : charge ~50-62 %
   Les salles SAL-001..008 (celles du CSV) contiennent :
     critiques = 2, 4, 7 ; sous-utilisees = 3, 5 ; normales = 1, 6, 8.
   Modele : charge = base + cycle jour/nuit - baisse week-end + bruit
            temperature = 21 + bonus + tendance saisonniere + 0.2*charge + bruit
            puissance (W) = P_nominale * (0.35 + 0.65*charge/100) * (1 +/- 5 %)
   Le 01/01/2026 est un jeudi => d % 7 IN (2,3) = samedi/dimanche.        */
;WITH jours AS (SELECT n - 1 AS d FROM #nums WHERE n <= 181),   -- 01/01 .. 30/06
slots AS (SELECT n - 1 AS s FROM #nums WHERE n <= 6),           -- 0h,4h,...,20h
g0 AS (
    SELECT sv.id_serveur,
           sv.puissance_nominale_w AS pw,
           sv.date_installation,
           sv.date_hors_service,
           CAST(SUBSTRING(ba.code_salle, 5, 3) AS INT) AS sal_n,
           j.d, sl.s,
           DATEADD(HOUR, sl.s * 4,
                   CAST(DATEADD(DAY, j.d, CAST('20260101' AS DATETIME2(0))) AS DATETIME2(0))) AS ts
    FROM dbo.SERVEUR sv
    JOIN dbo.BAIE ba ON ba.id_baie = sv.id_baie
    CROSS JOIN jours j
    CROSS JOIN slots sl
),
g AS (
    SELECT * FROM g0
    WHERE ts >= date_installation
      AND (date_hors_service IS NULL OR ts < date_hors_service)
)
INSERT dbo.RELEVE (id_serveur, horodatage, charge_cpu_pct, temperature_c, consommation_w)
SELECT g.id_serveur,
       g.ts,
       CAST(ch.v AS DECIMAL(5,2)),
       CAST(21 + p.bonus + 3.0 * g.d / 181.0 + 0.2 * ch.v + (r.r2 - 0.5) * 3 AS DECIMAL(5,2)),
       CAST(g.pw * (0.35 + 0.65 * ch.v / 100.0) * (1 + (r.r3 - 0.5) * 0.10) AS DECIMAL(8,2))
FROM g
CROSS APPLY (SELECT
        base  = CASE WHEN g.sal_n IN (2,4,7,15,28,41,52)  THEN 78.0
                     WHEN g.sal_n IN (3,5,9,18,30,44,57)  THEN 22.0
                     ELSE 50.0 + (g.sal_n % 7) * 2 END,
        bonus = CASE WHEN g.sal_n IN (2,4,7,15,28,41,52)  THEN 6.0
                     WHEN g.sal_n IN (3,5,9,18,30,44,57)  THEN -2.0
                     ELSE 0.0 END) p
CROSS APPLY (SELECT
        r1 = (ABS(CAST(CHECKSUM(g.id_serveur, g.d, g.s, 1) AS BIGINT)) % 10000) / 10000.0,
        r2 = (ABS(CAST(CHECKSUM(g.id_serveur, g.d, g.s, 2) AS BIGINT)) % 10000) / 10000.0,
        r3 = (ABS(CAST(CHECKSUM(g.id_serveur, g.d, g.s, 3) AS BIGINT)) % 10000) / 10000.0) r
CROSS APPLY (SELECT charge_raw =
          p.base
        + 12.0 * SIN((g.s * 4 - 6) * PI() / 12.0)                 -- cycle jour/nuit
        - CASE WHEN g.d % 7 IN (2,3) THEN 8.0 ELSE 0.0 END        -- week-end
        + 4.0 * g.d / 181.0                                       -- montee progressive
        + (r.r1 - 0.5) * 20.0) cr                                 -- bruit
CROSS APPLY (SELECT v = CASE WHEN cr.charge_raw < 2.0  THEN 2.0
                             WHEN cr.charge_raw > 99.0 THEN 99.0
                             ELSE cr.charge_raw END) ch;

DROP TABLE IF EXISTS #nums;
GO

/* ---------- 6. VERIFICATIONS (a lire et a mettre dans le rapport) ---------- */
SELECT 'SITE' AS tbl, COUNT(*) AS nb FROM dbo.SITE
UNION ALL SELECT 'SALLE',   COUNT(*) FROM dbo.SALLE
UNION ALL SELECT 'BAIE',    COUNT(*) FROM dbo.BAIE
UNION ALL SELECT 'SERVEUR', COUNT(*) FROM dbo.SERVEUR
UNION ALL SELECT 'RELEVE',  COUNT(*) FROM dbo.RELEVE;

-- Salles du CSV presentes dans l'OLTP ? (doit renvoyer 8)
SELECT COUNT(*) AS salles_csv_presentes
FROM dbo.SALLE WHERE code_salle BETWEEN 'SAL-001' AND 'SAL-008';

-- Contrastes entre salles (SAL-001..008)
SELECT ba.code_salle,
       COUNT(*)                                  AS nb_releves,
       CAST(AVG(r.charge_cpu_pct) AS DECIMAL(5,1)) AS cpu_moy,
       CAST(AVG(r.temperature_c)  AS DECIMAL(5,1)) AS temp_moy,
       CAST(MAX(r.temperature_c)  AS DECIMAL(5,1)) AS temp_max,
       CAST(AVG(r.consommation_w) AS DECIMAL(7,1)) AS puissance_moy_w
FROM dbo.RELEVE r
JOIN dbo.SERVEUR s ON s.id_serveur = r.id_serveur
JOIN dbo.BAIE ba   ON ba.id_baie   = s.id_baie
WHERE ba.code_salle BETWEEN 'SAL-001' AND 'SAL-008'
GROUP BY ba.code_salle
ORDER BY ba.code_salle;

-- Controles d'integrite : doivent tous renvoyer 0
SELECT COUNT(*) AS releves_hors_periode
FROM dbo.RELEVE WHERE horodatage < '20260101' OR horodatage >= '20260701';

SELECT COUNT(*) AS doublons_serveur_ts FROM (
    SELECT id_serveur, horodatage FROM dbo.RELEVE
    GROUP BY id_serveur, horodatage HAVING COUNT(*) > 1) x;
