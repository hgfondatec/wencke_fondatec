{{ config(
    materialized = 'table',
    schema = 'wencke',
    tags = ['silver', 'sortimentpreise']
) }}

WITH basis AS (

    SELECT
        sp.*,

        adr_nr::text AS preis_adresse_norm,
        artikel::text AS preis_artikel_norm,

        LENGTH(artikel::text) = 4 AS ist_warengruppe,

        CASE
            WHEN gueltig_ab IS NULL
              OR gueltig_bis IS NULL
              OR gueltig_ab > gueltig_bis
                THEN 'Unbekannt'

            WHEN CURRENT_DATE BETWEEN gueltig_ab AND gueltig_bis
                THEN 'Gültig'

            WHEN gueltig_ab > CURRENT_DATE
                THEN 'Zukünftig'

            WHEN gueltig_bis < CURRENT_DATE
                THEN 'Abgelaufen'

            ELSE 'Unbekannt'
        END AS preis_status,

        CONCAT(
            COALESCE(artikel::text, ''),
            '_',
            COALESCE(mandant::text, '')
        ) AS artikel_key,

        CONCAT(
            COALESCE(adr_nr::text, ''),
            '_',
            COALESCE(mandant::text, '')
        ) AS adress_key

    FROM {{ ref('bronze_wencke_artikel_sortimentpreise') }} sp

    WHERE satz_aktiv IS TRUE

),

ranking AS (

    SELECT
        *,

        ROW_NUMBER() OVER (

            PARTITION BY
                mandant,
                preis_adresse_norm,
                preis_artikel_norm,
                preis_status

            ORDER BY

                CASE
                    WHEN preis_status = 'Gültig'
                    THEN gueltig_ab
                END DESC NULLS LAST,

                CASE
                    WHEN preis_status = 'Zukünftig'
                    THEN gueltig_ab
                END ASC NULLS LAST,

                CASE
                    WHEN preis_status = 'Abgelaufen'
                    THEN gueltig_bis
                END DESC NULLS LAST,

                gueltig_bis DESC NULLS LAST,
                gueltig_ab DESC NULLS LAST

        ) AS quellpreis_rang

    FROM basis

),

reduziert AS (

    SELECT
        *,

        preis_status = 'Gültig'
            AS ist_heute_gueltig,

        preis_status = 'Zukünftig'
            AS ist_zukuenftig,

        preis_status = 'Abgelaufen'
            AS ist_abgelaufen

    FROM ranking

    WHERE quellpreis_rang = 1

),

referenzpreise AS (

    SELECT
        *,

        ROW_NUMBER() OVER (

            PARTITION BY
                mandant,
                preis_adresse_norm,
                preis_artikel_norm

            ORDER BY
                CASE
                    WHEN ist_heute_gueltig THEN 1
                    WHEN ist_zukuenftig THEN 2
                    WHEN ist_abgelaufen THEN 3
                    ELSE 4
                END

        ) AS referenzpreis_rang,

        MIN(gueltig_ab) FILTER (
            WHERE ist_zukuenftig
        ) OVER preis_window
            AS naechster_preis_ab,

        BOOL_OR(
            ist_heute_gueltig
        ) OVER preis_window
            AS hat_gueltigen_preis,

        BOOL_OR(
            ist_zukuenftig
        ) OVER preis_window
            AS hat_zukuenftigen_preis,

        BOOL_OR(
            ist_abgelaufen
        ) OVER preis_window
            AS hat_abgelaufenen_preis

    FROM reduziert

    WINDOW preis_window AS (

        PARTITION BY
            mandant,
            preis_adresse_norm,
            preis_artikel_norm

    )

)

SELECT
    *,

    referenzpreis_rang = 1
        AS ist_referenzpreis_quelle,

    CASE
        WHEN hat_gueltigen_preis THEN 'Gültig'
        WHEN hat_zukuenftigen_preis THEN 'Zukünftig'
        WHEN hat_abgelaufenen_preis THEN 'Abgelaufen'
        ELSE 'Unbekannt'
    END AS preis_status_quelle,

    CASE
        WHEN hat_zukuenftigen_preis THEN 'Mit Nachfolger'
        ELSE 'Ohne Nachfolger'
    END AS hat_nl_quelle

FROM referenzpreise