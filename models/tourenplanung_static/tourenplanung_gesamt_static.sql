{{
    config(
        materialized = 'table',
        schema = 'tourenplanung'
    )
}}

WITH zyklus AS (

    SELECT *
    FROM reporting_tourenplanung_static.tourenplanung_zyklus

),

touren AS (

    SELECT *
    FROM reporting_tourenplanung_static.tourenplanung_tour

),

stopps AS (

    SELECT *
    FROM reporting_tourenplanung_static.tourenplanung_tour_stop

),

aktuelle_kunden AS (

    SELECT *
    FROM {{ ref('tourenplanung_prioritaet_static') }}

)

SELECT

    -- Planungszyklus
    z.planungs_id,
    z.vertreter_key,
    z.vertreter,
    z.mandant,
    z.planung_von,
    z.planung_bis,
    z.planungsstatus,
    z.scoring_datum,
    z.erstellt_am AS planung_erstellt_am,

    -- Depot
    z.depot_name,
    z.depot_latitude,
    z.depot_longitude,

    -- Tour
    t.tour_id,
    t.tour,
    t.tour_datum,
    t.tour_reihenfolge,

    EXTRACT(WEEK FROM t.tour_datum)::integer
        AS kalenderwoche,

    EXTRACT(ISOYEAR FROM t.tour_datum)::integer
        AS kalenderjahr,

    TO_CHAR(t.tour_datum, 'IYYY-"KW"IW')
        AS jahr_kalenderwoche,

    t.anzahl_kunden AS tour_anzahl_kunden,
    t.anzahl_standorte AS tour_anzahl_standorte,
    t.anzahl_abc_kunden AS tour_anzahl_abc_kunden,

    t.radius_km,
    t.max_entfernung_km,
    t.mittlere_entfernung_km,

    t.fahrzeit_minuten AS tour_fahrzeit_minuten,
    t.besuchszeit_minuten AS tour_besuchszeit_minuten,
    t.gesamtdauer_minuten AS tour_gesamtdauer_minuten,

    t.score_summe AS tour_score_summe,
    t.score_mittelwert AS tour_score_mittelwert,
    t.geo_score AS tour_geo_score,
    t.fahrzeit_score AS tour_fahrzeit_score,
    t.gesamtbewertung AS tour_gesamtbewertung,
    t.finaler_score AS tour_finaler_score,

    -- Kundenstammdaten
    s.tour_stop_id,
    s.stopp_nr,
    s.beleg_adress_key,
    s.adr_nr,
    s.adr_text,
    s.adr_strasse,
    s.adr_plz,
    s.adr_ort,
    s.adr_land,
    s.latitude,
    s.longitude,

    -- Wirtschaftliche Kennzahlen bei Planung
    s.umsatz_dieses_jahr,
    s.umsatz_vorjahr_ytd,
    s.rohertrag_dieses_jahr,
    s.rohertragsquote_prozent,
    s.umsatzentwicklung_prozent,

    -- Besuchsinformationen bei Planung
    s.adr_abc_kunde,
    s.besuchsberichte_soll,
    s.besuch_ist,
    s.letzter_besuch,
    s.tage_seit_letztem_besuch,

    -- Scoring bei Planung
    s.score_umsatz,
    s.score_rohertrag,
    s.score_entwicklung,
    s.score_besuch,
    s.score_letzter_besuch,
    s.score_abc,
    s.score_gesamt,
    s.prioritaet_rang,

    -- Geografisches Kundenumfeld
    s.kunden_radius_10km,
    s.kunden_radius_20km,
    s.kunden_radius_30km,
    s.kunden_radius_50km,

    -- Geplanter Besuch
    s.besuchszeit_minuten,
    s.ankunft_minuten,

    -- Aktuelle Kundeninformationen
    k.umsatz_dieses_jahr AS umsatz_aktuell,
    k.umsatzentwicklung_prozent AS umsatzentwicklung_aktuell,
    k.rohertrag_dieses_jahr AS rohertrag_aktuell,
    k.score_gesamt AS score_gesamt_aktuell,
    k.adr_abc_kunde AS adr_abc_kunde_aktuell,
    k.besuchsberichte_soll AS besuchsberichte_soll_aktuell,
    k.besuch_ist AS besuch_ist_aktuell,
    k.letzter_besuch AS letzter_besuch_aktuell,

    -- Vorläufiger Planungsstatus
    CASE
        WHEN t.tour_datum > CURRENT_DATE
            THEN 'Geplant'
        WHEN t.tour_datum = CURRENT_DATE
            THEN 'Heute geplant'
        ELSE 'Besuchskontrolle offen'
    END AS besuchsstatus

FROM zyklus z

INNER JOIN touren t
    ON z.planungs_id = t.planungs_id

INNER JOIN stopps s
    ON t.tour_id = s.tour_id
   AND t.planungs_id = s.planungs_id

LEFT JOIN aktuelle_kunden k
    ON s.beleg_adress_key = k.beleg_adress_key
   AND z.vertreter_key = k.vertreter_key