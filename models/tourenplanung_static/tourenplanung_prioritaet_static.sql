{{
    config(
        materialized = 'table',
        schema = 'tourenplanung'
    )
}}

SELECT

    -- ==================================================
    -- KUNDENSTAMMDATEN
    -- ==================================================

    beleg_adress_key,
    adr_nr,
    adr_text,
    adr_strasse,
    adr_plz,
    adr_ort,
    adr_land,

    -- Adressgruppe

    adr_adressgruppe_name,
    adr_adressgruppe_key,

    -- Vertreter

    vertreter_key,
    vertreter,

    -- Geodaten

    latitude,
    longitude,

    -- ==================================================
    -- WIRTSCHAFTLICHE KENNZAHLEN
    -- ==================================================

    umsatz_dieses_jahr,
    umsatz_vorjahr_ytd,
    rohertrag_dieses_jahr,
    rohertragsquote_prozent,
    umsatzentwicklung_prozent,

    -- ==================================================
    -- BESUCHSINFORMATIONEN
    -- ==================================================

    adr_abc_kunde,
    besuchsberichte_soll,
    besuch_ist,
    letzter_besuch,

    -- ==================================================
    -- NEU: PFLICHTKATEGORIEN UND CROSS-SELLING
    -- ==================================================

    anzahl_pflichtkategorien,

    anzahl_pflichtkategorien_abgedeckt,

    anzahl_pflichtkategorien_offen,

    anzahl_pflichtkategorien_bewertbar,

    anzahl_pflichtkategorien_nicht_bewertbar,

    pflichtkategorien_abdeckung_prozent,

    pflichtkategorien_lueckenquote,

    pflichtkategorien_offen_text,

    pflichtkategorien_kundenstatus,

    pflichtkategorien_status,

    pflichtkategorien_berechnungsdatum,

    -- ==================================================
    -- EINZELNE SCORING-KRITERIEN
    -- ==================================================

    score_umsatz,
    score_rohertrag,
    score_entwicklung,
    score_besuch,
    score_letzter_besuch,
    score_abc,

    -- Neues Scoring-Kriterium

    score_pflichtkategorien,

    ist_pflichtkategorien_scoring,

    -- ==================================================
    -- GESAMTSCORING
    -- ==================================================

    score_gesamt_bisher,

    score_gesamt,

    score_veraenderung,

    -- ==================================================
    -- PRIORITÄTSRANG PRO VERTRETER
    -- ==================================================

    ROW_NUMBER() OVER (

        PARTITION BY vertreter_key

        ORDER BY
            score_gesamt DESC,
            beleg_adress_key

    ) AS prioritaet_rang

FROM {{ ref('tourenplanung_scoring_static') }}

-- ==================================================
-- GÜLTIGE GEOGRAFISCHE KOORDINATEN
-- ==================================================

WHERE latitude BETWEEN -90 AND 90

  AND longitude BETWEEN -180 AND 180

  AND NOT (
      latitude = 0
      AND longitude = 0
  )