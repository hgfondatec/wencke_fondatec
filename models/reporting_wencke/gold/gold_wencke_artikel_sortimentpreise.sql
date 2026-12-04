{{ config(
    materialized = 'table',
    schema = 'wencke',
    tags = ['gold', 'sortimentpreise', 'monitoring']
) }}

/*
====================================================
1. REDUZIERTE SORTIMENTPREISE AUS SILVER
====================================================
*/

WITH sortimentpreise AS (

    SELECT *
    FROM {{ ref('silver_wencke_artikel_sortimentpreise') }}

    WHERE artikel IS NOT NULL
      AND adr_nr IS NOT NULL

),

/*
====================================================
2. ADRESSSTAMM
====================================================

Alle Adressen unabhängig vom Umsatz.
*/

adressen AS (

    SELECT DISTINCT
        beleg_mandant_id,
        adr_nr,
        adress_key,
        adr_text,
        praesident_ebene_1_bezeichnung,
        praesident_ebene_2_bezeichnung,
        praesident_ebene_3_bezeichnung

    FROM {{ ref('gold_wencke_adressen') }}

    WHERE adr_nr IS NOT NULL
      AND adress_key IS NOT NULL

),

/*
====================================================
3. ADRESSZUORDNUNG
====================================================

Debitor und Präsidentenebenen auflösen.
*/

adress_zuordnung AS (

    -- Debitor
    SELECT
        beleg_mandant_id AS mandant,
        adr_nr::text AS preis_adr_nr,
        adr_nr AS debitor_nr,
        adress_key AS debitor_adress_key,
        'Debitor' AS preis_herkunft,
        adr_text AS herkunft_bezeichnung,
        1 AS prioritaet

    FROM adressen

    UNION ALL

    -- Präsident 1
    SELECT
        beleg_mandant_id AS mandant,

        TRIM(SPLIT_PART(
            praesident_ebene_1_bezeichnung, '-', 1
        )) AS preis_adr_nr,

        adr_nr AS debitor_nr,
        adress_key AS debitor_adress_key,
        'Präsident 1' AS preis_herkunft,
        praesident_ebene_1_bezeichnung AS herkunft_bezeichnung,
        2 AS prioritaet

    FROM adressen

    WHERE NULLIF(
        praesident_ebene_1_bezeichnung, ''
    ) IS NOT NULL

    UNION ALL

    -- Präsident 2
    SELECT
        beleg_mandant_id AS mandant,

        TRIM(SPLIT_PART(
            praesident_ebene_2_bezeichnung, '-', 1
        )) AS preis_adr_nr,

        adr_nr AS debitor_nr,
        adress_key AS debitor_adress_key,
        'Präsident 2' AS preis_herkunft,
        praesident_ebene_2_bezeichnung AS herkunft_bezeichnung,
        3 AS prioritaet

    FROM adressen

    WHERE NULLIF(
        praesident_ebene_2_bezeichnung, ''
    ) IS NOT NULL

    UNION ALL

    -- Präsident 3
    SELECT
        beleg_mandant_id AS mandant,

        TRIM(SPLIT_PART(
            praesident_ebene_3_bezeichnung, '-', 1
        )) AS preis_adr_nr,

        adr_nr AS debitor_nr,
        adress_key AS debitor_adress_key,
        'Präsident 3' AS preis_herkunft,
        praesident_ebene_3_bezeichnung AS herkunft_bezeichnung,
        4 AS prioritaet

    FROM adressen

    WHERE NULLIF(
        praesident_ebene_3_bezeichnung, ''
    ) IS NOT NULL

),

/*
====================================================
4. DOPPELTE ADRESSZUORDNUNGEN ENTFERNEN
====================================================
*/

adress_zuordnung_eindeutig AS (

    SELECT DISTINCT ON (
        mandant,
        debitor_adress_key,
        preis_adr_nr
    )
        *

    FROM adress_zuordnung

    WHERE NULLIF(preis_adr_nr, '') IS NOT NULL

    ORDER BY
        mandant,
        debitor_adress_key,
        preis_adr_nr,
        prioritaet ASC

),

/*
====================================================
5. SORTIMENTPREISE AUF DEBITOREN ÜBERTRAGEN
====================================================

Warengruppen bleiben Warengruppen.
Keine Erweiterung auf Einzelartikel.
*/

preise AS (

    SELECT
        sp.*,

        a.debitor_nr,
        a.debitor_adress_key,
        a.preis_herkunft,
        a.herkunft_bezeichnung,
        a.prioritaet,

        sp.artikel::text AS preisobjekt,

        CASE
            WHEN sp.ist_warengruppe
                THEN 'Warengruppe'
            ELSE 'Artikel'
        END AS artikel_preis_herkunft

    FROM sortimentpreise sp

    INNER JOIN adress_zuordnung_eindeutig a
        ON sp.mandant = a.mandant
       AND sp.preis_adresse_norm = a.preis_adr_nr

),

/*
====================================================
6. FINALE PREISLOGIK AUF DEBITORENEBENE
====================================================

Priorisierung:

1. Heute gültig
2. Zukünftig
3. Abgelaufen
4. Unbekannt
*/

preis_logik AS (

    SELECT
        *,

        ROW_NUMBER() OVER (

            PARTITION BY
                mandant,
                debitor_adress_key,
                preisobjekt

            ORDER BY

                -- Gültigkeitspriorität
                CASE
                    WHEN ist_heute_gueltig THEN 1
                    WHEN ist_zukuenftig THEN 2
                    WHEN ist_abgelaufen THEN 3
                    ELSE 4
                END ASC,

                -- Gültig: Debitor vor Präsidenten
                CASE
                    WHEN ist_heute_gueltig
                    THEN prioritaet
                END ASC,

                -- Gültig: neuesten Start bevorzugen
                CASE
                    WHEN ist_heute_gueltig
                    THEN gueltig_ab
                END DESC NULLS LAST,

                -- Zukunft: frühesten Start bevorzugen
                CASE
                    WHEN ist_zukuenftig
                    THEN gueltig_ab
                END ASC NULLS LAST,

                -- Zukunft: Adresspriorität
                CASE
                    WHEN ist_zukuenftig
                    THEN prioritaet
                END ASC,

                -- Abgelaufen: letztes Gültigkeitsende
                CASE
                    WHEN ist_abgelaufen
                    THEN gueltig_bis
                END DESC NULLS LAST,

                -- Abgelaufen: Adresspriorität
                CASE
                    WHEN ist_abgelaufen
                    THEN prioritaet
                END ASC,

                -- Weitere Tie-Breaker
                gueltig_bis DESC NULLS LAST,
                gueltig_ab DESC NULLS LAST,
                preis_adresse_norm

        ) AS monitoring_rang_debitor,

        -- Frühester zukünftiger Preis
        MIN(gueltig_ab) FILTER (
            WHERE ist_zukuenftig
        ) OVER debitor_window
            AS naechster_preis_ab_debitor,

        -- Existiert ein gültiger Preis?
        BOOL_OR(
            ist_heute_gueltig
        ) OVER debitor_window
            AS hat_gueltigen_preis_debitor,

        -- Existiert ein zukünftiger Preis?
        BOOL_OR(
            ist_zukuenftig
        ) OVER debitor_window
            AS hat_zukuenftigen_preis_debitor,

        -- Existiert ein abgelaufener Preis?
        BOOL_OR(
            ist_abgelaufen
        ) OVER debitor_window
            AS hat_abgelaufenen_preis_debitor

    FROM preise

    WINDOW debitor_window AS (

        PARTITION BY
            mandant,
            debitor_adress_key,
            preisobjekt

    )

),

/*
====================================================
7. NUR REFERENZPREISE BEHALTEN
====================================================

Eine Zeile je Mandant, Debitor und Preisobjekt.
*/

referenzpreise AS (

    SELECT
        *,

        TRUE AS ist_referenzpreis,

        -- Finaler Preisstatus
        CASE
            WHEN hat_gueltigen_preis_debitor
                THEN 'Gültig'

            WHEN hat_zukuenftigen_preis_debitor
                THEN 'Zukünftig'

            WHEN hat_abgelaufenen_preis_debitor
                THEN 'Abgelaufen'

            ELSE 'Unbekannt'
        END AS preis_status_debitor,

        -- Sortierreihenfolge Power BI
        CASE
            WHEN hat_gueltigen_preis_debitor THEN 1
            WHEN hat_zukuenftigen_preis_debitor THEN 2
            WHEN hat_abgelaufenen_preis_debitor THEN 3
            ELSE 4
        END AS preis_status_debitor_sort,

        -- Nachfolgerinformationen
        CASE
            WHEN hat_zukuenftigen_preis_debitor
                THEN 'Mit Nachfolger'
            ELSE 'Ohne Nachfolger'
        END AS hat_nl_debitor,

        -- Gültigkeitslücke nach Preisablauf
        (
            NOT hat_gueltigen_preis_debitor
            AND hat_zukuenftigen_preis_debitor
            AND hat_abgelaufenen_preis_debitor
        ) AS hat_gueltigkeitsluecke_debitor,

        -- Eindeutiger Key für das Monitoring
        CONCAT(
            mandant::text,
            '_',
            debitor_nr::text,
            '_',
            preisobjekt
        ) AS monitoring_key

    FROM preis_logik

    WHERE monitoring_rang_debitor = 1

),

/*
====================================================
8. UMSATZ AUF ARTIKELEBENE
====================================================
*/

umsatz_artikel AS MATERIALIZED (

    SELECT
        mandant,
        adress_key,
        pos_artikel_nr::text AS preisobjekt,

        SUM(
            rechnung_umsatz_vor_bonus_calc
        ) AS gesamtumsatz,

        SUM(rechnung_umsatz_vor_bonus_calc) FILTER (
            WHERE bel_date >= DATE_TRUNC(
                'YEAR', CURRENT_DATE
            )
        ) AS umsatz_aktuelles_jahr,

        SUM(rechnung_umsatz_vor_bonus_calc) FILTER (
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

    GROUP BY
        mandant,
        adress_key,
        pos_artikel_nr::text

),

/*
====================================================
9. ARTIKEL-WARENGRUPPEN-ZUORDNUNG
====================================================

Nur für die Umsatzaggregation.
Keine Vervielfachung der Sortimentpreise.

Mehrdeutige Artikelzuordnungen werden nicht
für die Warengruppenumsätze verwendet.
*/

artikelstamm AS (

    SELECT
        art_artikelnummer::text AS artikel_nummer,
        MIN(art_warengruppe::text) AS warengruppe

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
10. UMSATZ AUF WARENGRUPPENEBENE
====================================================
*/

umsatz_warengruppe AS (

    SELECT
        u.mandant,
        u.adress_key,
        a.warengruppe AS preisobjekt,

        SUM(
            u.gesamtumsatz
        ) AS gesamtumsatz,

        SUM(
            u.umsatz_aktuelles_jahr
        ) AS umsatz_aktuelles_jahr,

        SUM(
            u.umsatz_vorjahr
        ) AS umsatz_vorjahr

    FROM umsatz_artikel u

    INNER JOIN artikelstamm a
        ON u.preisobjekt = a.artikel_nummer

    GROUP BY
        u.mandant,
        u.adress_key,
        a.warengruppe

),

/*
====================================================
11. UMSATZEBENEN ZUSAMMENFÜHREN
====================================================
*/

umsatz AS (

    SELECT
        *,
        'Artikel' AS umsatz_ebene

    FROM umsatz_artikel

    UNION ALL

    SELECT
        *,
        'Warengruppe' AS umsatz_ebene

    FROM umsatz_warengruppe

)

/*
====================================================
12. FINALE AUSGABE
====================================================

Umsatz ist ausschließlich eine Zusatzinformation.
*/

SELECT
    p.*,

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

FROM referenzpreise p

LEFT JOIN umsatz u
    ON u.mandant = p.mandant
   AND u.adress_key = p.debitor_adress_key
   AND u.preisobjekt = p.preisobjekt
   AND u.umsatz_ebene = p.artikel_preis_herkunft