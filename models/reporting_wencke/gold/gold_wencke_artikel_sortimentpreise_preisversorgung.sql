{{ config(
    materialized = 'table',
    schema = 'wencke',
    tags = ['gold', 'sortimentpreise', 'preisversorgung']
) }}

/*
====================================================
1. MONITORING ALS AUSGANGSBASIS
====================================================

Präsidentenpreise wurden bereits auf Debitoren
übertragen.

Artikel und Warengruppen werden bisher getrennt
betrachtet.
*/

WITH monitoring AS (

    SELECT *
    FROM {{ ref('gold_wencke_artikel_sortimentpreise') }}

),

/*
====================================================
2. ARTIKELSTAMM
====================================================

Artikel ihrer Warengruppe zuordnen.

Mehrdeutige Warengruppenzuordnungen werden
nicht automatisch aufgelöst.
*/

artikelstamm AS (

    SELECT
        art_artikelnummer::text AS artikel_nummer,

        MIN(
            art_warengruppe::text
        ) AS warengruppe

    FROM {{ ref('gold_wencke_artikel_attribute') }}

    WHERE art_artikelnummer IS NOT NULL
      AND art_warengruppe IS NOT NULL

    GROUP BY
        art_artikelnummer::text

    HAVING COUNT(
        DISTINCT art_warengruppe::text
    ) = 1

),

/*
====================================================
3. UMSATZ JE DEBITOR UND ARTIKEL
====================================================

Aktuelles Jahr und Vorjahr.

Kein HAVING-Filter auf Umsatz.
*/

umsatz AS MATERIALIZED (

    SELECT
        mandant,
        adress_key AS debitor_adress_key,
        pos_artikel_nr::text AS artikel_nummer,

        SUM(
            rechnung_umsatz_vor_bonus_calc
        ) AS gesamtumsatz,

        SUM(
            rechnung_umsatz_vor_bonus_calc
        ) FILTER (
            WHERE bel_date >= DATE_TRUNC(
                'YEAR', CURRENT_DATE
            )
        ) AS umsatz_aktuelles_jahr,

        SUM(
            rechnung_umsatz_vor_bonus_calc
        ) FILTER (
            WHERE bel_date < DATE_TRUNC(
                'YEAR', CURRENT_DATE
            )
        ) AS umsatz_vorjahr

    FROM {{ ref('gold_wencke_facts_belege_positionen') }}

    WHERE bel_date >=
        DATE_TRUNC('YEAR', CURRENT_DATE)
        - INTERVAL '1 YEAR'

      AND bel_date <
        DATE_TRUNC('YEAR', CURRENT_DATE)
        + INTERVAL '1 YEAR'

      AND adress_key IS NOT NULL
      AND pos_artikel_nr IS NOT NULL

    GROUP BY
        mandant,
        adress_key,
        pos_artikel_nr::text

),

/*
====================================================
4. RELEVANTE KUNDEN-ARTIKEL-KOMBINATIONEN
====================================================

A: Kombinationen aus den Belegpositionen

B: Alle konkreten Artikelpreise aus dem Monitoring,
   unabhängig vom Umsatz.

UNION verhindert doppelte Kombinationen.
*/

relevante_kombinationen AS (

    SELECT
        mandant,
        debitor_adress_key,
        artikel_nummer

    FROM umsatz

    UNION

    SELECT
        mandant,
        debitor_adress_key,
        preisobjekt AS artikel_nummer

    FROM monitoring

    WHERE artikel_preis_herkunft = 'Artikel'

),

/*
====================================================
5. WARENGRUPPE ERGÄNZEN
====================================================
*/

kombinationen AS MATERIALIZED (

    SELECT
        k.*,
        a.warengruppe

    FROM relevante_kombinationen k

    LEFT JOIN artikelstamm a
        ON k.artikel_nummer = a.artikel_nummer

),

/*
====================================================
6. DIREKTE ARTIKELPREISE
====================================================

Enthält auch Artikelpreise, die bereits über
Präsidenten auf Debitoren übertragen wurden.
*/

artikelpreise AS (

    SELECT
        m.*,

        m.preisobjekt AS artikel_nummer,

        1 AS artikel_prioritaet

    FROM monitoring m

    WHERE m.artikel_preis_herkunft = 'Artikel'

),

/*
====================================================
7. WARENGRUPPENPREISE
====================================================

Warengruppenpreise ausschließlich auf relevante
Kunden-Artikel-Kombinationen übertragen.

Keine vollständige Vervielfachung.
*/

warengruppenpreise AS (

    SELECT
        m.*,

        k.artikel_nummer,

        2 AS artikel_prioritaet

    FROM kombinationen k

    INNER JOIN monitoring m
        ON m.mandant = k.mandant

       AND m.debitor_adress_key =
           k.debitor_adress_key

       AND m.preisobjekt = k.warengruppe

       AND m.artikel_preis_herkunft = 'Warengruppe'

),

/*
====================================================
8. ALLE MÖGLICHEN PREISQUELLEN
====================================================
*/

preiskandidaten AS (

    SELECT *
    FROM artikelpreise

    UNION ALL

    SELECT *
    FROM warengruppenpreise

),

/*
====================================================
9. FINALE PREISFINDUNG
====================================================

Gültig -> Zukünftig -> Abgelaufen -> Unbekannt

Bei gültigen Preisen:

Debitor -> P1 -> P2 -> P3

Innerhalb derselben Adresspriorität:

Artikel -> Warengruppe
*/

preis_logik AS (

    SELECT
        p.*,

        ROW_NUMBER() OVER (

            PARTITION BY
                mandant,
                debitor_adress_key,
                artikel_nummer

            ORDER BY

                -- Gültigkeitspriorität
                CASE
                    WHEN preis_status_debitor = 'Gültig'
                        THEN 1

                    WHEN preis_status_debitor = 'Zukünftig'
                        THEN 2

                    WHEN preis_status_debitor = 'Abgelaufen'
                        THEN 3

                    ELSE 4
                END ASC,

                -- GÜLTIG: Debitor -> Präsident
                CASE
                    WHEN ist_heute_gueltig
                    THEN prioritaet
                END ASC,

                -- GÜLTIG: Artikel -> Warengruppe
                CASE
                    WHEN ist_heute_gueltig
                    THEN artikel_prioritaet
                END ASC,

                -- GÜLTIG: neuesten Start bevorzugen
                CASE
                    WHEN ist_heute_gueltig
                    THEN gueltig_ab
                END DESC NULLS LAST,

                -- ZUKUNFT: frühesten Start bevorzugen
                CASE
                    WHEN ist_zukuenftig
                    THEN gueltig_ab
                END ASC NULLS LAST,

                -- ZUKUNFT: Adresspriorität
                CASE
                    WHEN ist_zukuenftig
                    THEN prioritaet
                END ASC,

                -- ZUKUNFT: Artikelpriorität
                CASE
                    WHEN ist_zukuenftig
                    THEN artikel_prioritaet
                END ASC,

                -- ABGELAUFEN: letztes Gültigkeitsende
                CASE
                    WHEN ist_abgelaufen
                    THEN gueltig_bis
                END DESC NULLS LAST,

                -- ABGELAUFEN: Adresspriorität
                CASE
                    WHEN ist_abgelaufen
                    THEN prioritaet
                END ASC,

                -- ABGELAUFEN: Artikelpriorität
                CASE
                    WHEN ist_abgelaufen
                    THEN artikel_prioritaet
                END ASC,

                -- ABGELAUFEN: neuesten Start bevorzugen
                CASE
                    WHEN ist_abgelaufen
                    THEN gueltig_ab
                END DESC NULLS LAST,

                -- Weitere Tie-Breaker
                gueltig_bis DESC NULLS LAST,
                gueltig_ab DESC NULLS LAST,
                preis_adresse_norm,
                preisobjekt

        ) AS preisversorgung_rang,

        -- Existiert irgendein gültiger Preis?
        BOOL_OR(
            hat_gueltigen_preis_debitor
        ) OVER preis_window
            AS hat_gueltigen_preis_artikel,

        -- Existiert irgendein zukünftiger Preis?
        BOOL_OR(
            hat_zukuenftigen_preis_debitor
        ) OVER preis_window
            AS hat_zukuenftigen_preis_artikel,

        -- Existiert irgendein abgelaufener Preis?
        BOOL_OR(
            hat_abgelaufenen_preis_debitor
        ) OVER preis_window
            AS hat_abgelaufenen_preis_artikel,

        -- Frühester zukünftiger Preis über alle Quellen
        MIN(
            naechster_preis_ab_debitor
        ) OVER preis_window
            AS naechster_preis_ab_artikel

    FROM preiskandidaten p

    WINDOW preis_window AS (

        PARTITION BY
            mandant,
            debitor_adress_key,
            artikel_nummer

    )

),

/*
====================================================
10. EIN REFERENZPREIS JE DEBITOR UND ARTIKEL
====================================================
*/

referenzpreise AS (

    SELECT *
    FROM preis_logik

    WHERE preisversorgung_rang = 1

),

/*
====================================================
11. FINALE PREISVERSORGUNG
====================================================

Alle relevanten Kunden-Artikel-Kombinationen bleiben
enthalten, auch wenn kein Sortimentpreis existiert.
*/

preisversorgung AS (

    SELECT
        k.mandant,
        k.debitor_adress_key,
        k.artikel_nummer,
        k.warengruppe,

        -- Konkreter Artikel-Key
        CONCAT(
            k.artikel_nummer,
            '_',
            k.mandant::text
        ) AS artikel_key,

        -- Eindeutiger Key auf Kunden-Artikelebene
        CONCAT(
            k.debitor_adress_key,
            '_',
            k.artikel_nummer
        ) AS preisversorgung_key,

        -- Ursprüngliche Preisquelle
        p.adr_nr AS preis_adr_nr,
        p.adress_key AS preis_adress_key,
        p.artikel_key AS preisobjekt_key,
        p.preisobjekt,
        p.preis_herkunft,
        p.herkunft_bezeichnung,
        p.artikel_preis_herkunft,
        p.prioritaet,
        p.artikel_prioritaet,

        -- Preisinformationen aus BüroWARE
        p.gueltig_ab,
        p.gueltig_bis,
        p.stuetungswert,
        p.l_sonder_ek,
        p.art_stuetzung,
        p.fap_aktuell,
        p.naturalrabatt,
        p.kew,
        p.sonder_ek,
        p.kunde_vk,
        p.rohertrag_marge,
        p.l_preis,
        p.rabatt_plus_minus,
        p.rabatt_zeichen,
        p.satz_aktiv,

        -- Existiert überhaupt ein Sortimentpreis?
        p.preisversorgung_rang IS NOT NULL
            AS hat_sortimentpreis,

        -- Eindeutiger Referenzpreis
        p.preisversorgung_rang = 1 IS TRUE
            AS ist_referenzpreis,

        -- Gültigkeitsflags über alle Preisquellen
        COALESCE(
            p.hat_gueltigen_preis_artikel,
            FALSE
        ) AS hat_gueltigen_preis_artikel,

        COALESCE(
            p.hat_zukuenftigen_preis_artikel,
            FALSE
        ) AS hat_zukuenftigen_preis_artikel,

        COALESCE(
            p.hat_abgelaufenen_preis_artikel,
            FALSE
        ) AS hat_abgelaufenen_preis_artikel,

        -- Finaler Status auf Kunden-Artikelebene
        CASE
            WHEN p.preisversorgung_rang IS NULL
                THEN 'Kein Sortimentpreis'

            WHEN p.hat_gueltigen_preis_artikel
                THEN 'Gültig'

            WHEN p.hat_zukuenftigen_preis_artikel
                THEN 'Zukünftig'

            WHEN p.hat_abgelaufenen_preis_artikel
                THEN 'Abgelaufen'

            ELSE 'Unbekannt'
        END AS preis_status_debitor,

        -- Sortierreihenfolge Power BI
        CASE
            WHEN p.preisversorgung_rang IS NULL THEN 5
            WHEN p.hat_gueltigen_preis_artikel THEN 1
            WHEN p.hat_zukuenftigen_preis_artikel THEN 2
            WHEN p.hat_abgelaufenen_preis_artikel THEN 3
            ELSE 4
        END AS preis_status_debitor_sort,

        -- Nachfolger
        p.naechster_preis_ab_artikel
            AS naechster_preis_ab_debitor,

        CASE
            WHEN p.preisversorgung_rang IS NULL
                THEN 'Kein Sortimentpreis'

            WHEN p.hat_zukuenftigen_preis_artikel
                THEN 'Mit Nachfolger'

            ELSE 'Ohne Nachfolger'
        END AS hat_nl_debitor,

        -- Gültigkeitslücke nach Preisablauf
        (
            NOT COALESCE(
                p.hat_gueltigen_preis_artikel,
                FALSE
            )

            AND COALESCE(
                p.hat_zukuenftigen_preis_artikel,
                FALSE
            )

            AND COALESCE(
                p.hat_abgelaufenen_preis_artikel,
                FALSE
            )
        ) AS hat_gueltigkeitsluecke_debitor,

        -- Umsatz des konkreten Artikels
        COALESCE(
            u.gesamtumsatz, 0
        ) AS gesamtumsatz,

        COALESCE(
            u.umsatz_aktuelles_jahr, 0
        ) AS umsatz_aktuelles_jahr,

        COALESCE(
            u.umsatz_vorjahr, 0
        ) AS umsatz_vorjahr,

        COALESCE(
            u.gesamtumsatz, 0
        ) <> 0 AS hat_nettoumsatz

    FROM kombinationen k

    LEFT JOIN referenzpreise p
        ON p.mandant = k.mandant

       AND p.debitor_adress_key =
           k.debitor_adress_key

       AND p.artikel_nummer =
           k.artikel_nummer

    LEFT JOIN umsatz u
        ON u.mandant = k.mandant

       AND u.debitor_adress_key =
           k.debitor_adress_key

       AND u.artikel_nummer =
           k.artikel_nummer

)

SELECT *
FROM preisversorgung