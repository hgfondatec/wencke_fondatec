{{ config(
    materialized = 'table',
    schema = 'tourenplanung'
) }}

WITH kunden_mit_umsatz AS (

    SELECT DISTINCT
        adress_key

    FROM {{ ref('gold_wencke_facts_belege_positionen') }}

    WHERE rechnung_umsatz_vor_bonus_calc > 0

),

geodaten AS (

    SELECT
        beleg_adress_key,
        latitude,
        longitude

    FROM reporting_tourenplanung.tourenplanung_geocoding

    WHERE geocoding_status = 'OK'
      AND latitude BETWEEN -90 AND 90
      AND longitude BETWEEN -180 AND 180
      AND NOT (latitude = 0 AND longitude = 0)

),

kunden AS (

    SELECT
        a.beleg_adress_key,
        a.adr_nr,
        a.adr_text,
        a.adr_strasse,
        a.adr_plz,
        a.adr_ort,
        a.adr_land,

        COALESCE(
            NULLIF(TRIM(a.adr_adressgruppe_name), ''),
            'Unbekannt'
        ) AS adr_adressgruppe_name,

        a.vertreter_key,
        a.adr_abc_kunde,
        a.besuchsberichte_soll,
        a.besuch_ist,
        a.letzter_besuch,

        g.latitude,
        g.longitude,

        0::numeric AS umsatz_historisch,

        'Potenzialkunde'::text AS kundentyp

    FROM {{ ref('gold_wencke_adressen') }} a

    INNER JOIN geodaten g
        ON a.beleg_adress_key = g.beleg_adress_key

    LEFT JOIN kunden_mit_umsatz u
        ON a.beleg_adress_key = u.adress_key

    WHERE u.adress_key IS NULL

      AND a.vertreter_key IN (
          '103_36',
          '111_36',
          '114_36',
          '115_36',
          '301_32',
          '307_32',
          '367_32',
          '767_32',
          '201_42',
          '206_42',
          '207_42',
          '209_42'
      )

)

SELECT *
FROM kunden