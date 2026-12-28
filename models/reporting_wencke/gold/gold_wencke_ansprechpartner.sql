{{ config(
    materialized = 'table',
    schema = 'wencke'
) }}

SELECT
    mandant,
    wencke_id,
    adr_wencke_id,

    CASE
        WHEN TRIM(adr_wencke_id) ~ '^[0-9]+-[0-9]+$'
        THEN
            SPLIT_PART(TRIM(adr_wencke_id), '-', 2)
            || '_' ||
            SPLIT_PART(TRIM(adr_wencke_id), '-', 1)::integer::text
        ELSE NULL
    END AS adress_key,

    anp_name,
    anp_vorname,
    anp_nachname,
    anp_position,
    anp_abteilung,
    anp_telefon,
    anp_mobiltelefon,
    anp_email,
    anp_strasse,
    anp_hausnummer,
    anp_plz,
    anp_ort,
    anp_land

FROM {{ ref('bronze_wencke_ansprechpartner') }}