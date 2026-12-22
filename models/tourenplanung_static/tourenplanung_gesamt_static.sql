{{ config(
    materialized = 'table',
    schema = 'tourenplanung'
) }}

-- Schlanke Power-BI-Ausgabe. Vollständige historische Daten
-- bleiben in den Tabellen der Tourenplanung erhalten.
WITH potenzialkunden AS (
    SELECT *
    FROM reporting_tourenplanung.tourenplanung_tour_potenzialkunde
),

potenzialkunden_anzahl AS (
    SELECT planungs_id, tour_id, COUNT(*) AS anzahl_potenzialkunden
    FROM potenzialkunden
    GROUP BY planungs_id, tour_id
),

stopps AS (
    -- Fest eingeplante Tourkunden
    SELECT
        planungs_id,
        tour_id,
        stopp_nr,
        beleg_adress_key,
        adr_nr,
        adr_text,
        adr_strasse,
        adr_plz,
        adr_ort,
        adr_land,
        latitude,
        longitude,
        umsatz_dieses_jahr,
        umsatz_vorjahr_ytd,
        rohertrag_dieses_jahr,
        rohertragsquote_prozent,
        umsatzentwicklung_prozent,
        adr_abc_kunde,
        besuchsberichte_soll,
        besuch_ist,
        letzter_besuch,
        tage_seit_letztem_besuch,
        score_umsatz,
        score_gesamt,
        prioritaet_rang,
        'Tourkunde'::text AS kundentyp,
        1 AS ist_tourkunde,
        0 AS ist_potenzialkunde,
        NULL::integer AS potenzial_nr,
        NULL::numeric AS entfernung_tour_km,
        CONCAT( 'T_', tour_stop_id ) AS tour_kunden_key,
        adr_adressgruppe_name,
        anzahl_pflichtkategorien,
        anzahl_pflichtkategorien_abgedeckt,
        anzahl_pflichtkategorien_offen,
        anzahl_pflichtkategorien_bewertbar,
        pflichtkategorien_abdeckung_prozent,
        pflichtkategorien_offen_text,
        pflichtkategorien_status,
        ist_pflichtkategorien_scoring
    FROM reporting_tourenplanung.tourenplanung_tour_stop

    UNION ALL

    -- Zusätzliche Potenzialkunden: kein eingefrorenes Kundenscoring
    SELECT
        planungs_id,
        tour_id,
        NULL AS stopp_nr,
        beleg_adress_key,
        adr_nr,
        adr_text,
        adr_strasse,
        adr_plz,
        adr_ort,
        adr_land,
        latitude,
        longitude,
        NULL AS umsatz_dieses_jahr,
        NULL AS umsatz_vorjahr_ytd,
        NULL AS rohertrag_dieses_jahr,
        NULL AS rohertragsquote_prozent,
        NULL AS umsatzentwicklung_prozent,
        adr_abc_kunde,
        besuchsberichte_soll,
        besuch_ist,
        letzter_besuch,
        NULL AS tage_seit_letztem_besuch,
        NULL AS score_umsatz,
        NULL AS score_gesamt,
        NULL AS prioritaet_rang,
        'Potenzialkunde'::text AS kundentyp,
        0 AS ist_tourkunde,
        1 AS ist_potenzialkunde,
        potenzial_nr,
        entfernung_tour_km,
        CONCAT( 'P_', potenzialkunde_id ) AS tour_kunden_key,
        adr_adressgruppe_name,
        NULL::integer AS anzahl_pflichtkategorien,
        NULL::integer AS anzahl_pflichtkategorien_abgedeckt,
        NULL::integer AS anzahl_pflichtkategorien_offen,
        NULL::integer AS anzahl_pflichtkategorien_bewertbar,
        NULL::numeric AS pflichtkategorien_abdeckung_prozent,
        NULL::text AS pflichtkategorien_offen_text,
        NULL::text AS pflichtkategorien_status,
        NULL::smallint AS ist_pflichtkategorien_scoring
    FROM potenzialkunden
)

SELECT
    -- Planungszyklus und Zeit
    z.planungs_id,
    z.vertreter_key,
    z.vertreter,
    z.mandant,
    z.planung_von,
    z.planung_bis,
    z.planungsstatus,
    z.scoring_datum,
    t.tour_datum,
    EXTRACT(WEEK FROM t.tour_datum)::integer AS kalenderwoche,
    EXTRACT(ISOYEAR FROM t.tour_datum)::integer AS kalenderjahr,
    TO_CHAR(
    t.tour_datum,
    'IYYY-"KW"IW'
    ) AS jahr_kalenderwoche,

    -- Tour und Depot
    t.tour_id,
    t.tour,
    t.tour_reihenfolge,
    z.depot_name,
    z.depot_latitude,
    z.depot_longitude,
    t.anzahl_kunden AS tour_anzahl_kunden,
    COALESCE(
    p.anzahl_potenzialkunden,
    0
    ) AS tour_anzahl_potenzialkunden,
    t.fahrzeit_minuten AS tour_fahrzeit_minuten,
    t.besuchszeit_minuten AS tour_besuchszeit_minuten,
    t.gesamtdauer_minuten AS tour_gesamtdauer_minuten,

    -- Kunde und Karte
    s.tour_kunden_key,
    s.beleg_adress_key,
    s.stopp_nr,
    s.adr_nr,
    s.adr_text,
    s.adr_strasse,
    s.adr_plz,
    s.adr_ort,
    s.adr_land,
    COALESCE(
    NULLIF(TRIM(s.adr_adressgruppe_name), ''),
    NULLIF(TRIM(k.adr_adressgruppe_name), ''),
    'Unbekannt'
    ) AS adr_adressgruppe_name,
    s.latitude,
    s.longitude,
    s.kundentyp,
    s.ist_tourkunde,
    s.ist_potenzialkunde,
    s.potenzial_nr,
    s.entfernung_tour_km,

    -- Wirtschaftliche Situation bei Planung
    s.umsatz_dieses_jahr,
    s.umsatz_vorjahr_ytd,
    s.umsatzentwicklung_prozent,
    s.rohertrag_dieses_jahr,
    s.rohertragsquote_prozent,
    s.adr_abc_kunde,
    s.score_gesamt,
    s.prioritaet_rang,

    -- Besuchsinformationen
    s.besuchsberichte_soll,
    s.besuch_ist,
    s.letzter_besuch,
    s.tage_seit_letztem_besuch,
    k.besuch_ist AS besuch_ist_aktuell,
    k.letzter_besuch AS letzter_besuch_aktuell,
    CASE

        WHEN s.ist_potenzialkunde = 1
            THEN 'Besuchsempfehlung'

        WHEN z.planungsvariante <> 'STANDARD'
            THEN 'Alternativtour'

        WHEN t.tour_datum > CURRENT_DATE
            THEN 'Geplant'

        WHEN t.tour_datum = CURRENT_DATE
            THEN 'Heute geplant'

        ELSE 'Besuchskontrolle offen'

    END AS besuchsstatus,

    -- Sortimentspotenzial bei Planung
    s.anzahl_pflichtkategorien,
    s.anzahl_pflichtkategorien_abgedeckt,
    s.anzahl_pflichtkategorien_offen,
    s.anzahl_pflichtkategorien_bewertbar,
    s.pflichtkategorien_abdeckung_prozent,
    s.pflichtkategorien_offen_text,
    s.pflichtkategorien_status,

    -- Planungsvarianten und Management
    z.planungsvariante,
    CASE

        WHEN z.planungsvariante = 'STANDARD'
            THEN 'Standardtour'

        ELSE z.planungsvariante

    END AS planungsvariante_anzeige,
    CASE

        WHEN z.planungsvariante = 'STANDARD'
            THEN 0

        ELSE 1

    END AS planungsvariante_sortierung,
    CASE

        WHEN z.planungsvariante = 'STANDARD'
         AND s.ist_tourkunde = 1
            THEN 1

        ELSE 0

    END AS ist_pflichtbesuch,
    CASE

        WHEN z.planungsvariante <> 'STANDARD'
         AND s.ist_tourkunde = 1
            THEN 1

        ELSE 0

    END AS ist_alternativbesuch,
    -- Kurze Besuchsgründe; offene Kategorien stehen separat
    -- in pflichtkategorien_offen_text.
    CASE
        WHEN s.ist_potenzialkunde = 1 THEN
            CONCAT_WS(
                ' · ',
                'Neukundenpotenzial',
                'Bisher kein positiver Rechnungsumsatz',
                CASE
                    WHEN s.entfernung_tour_km IS NOT NULL
                    THEN CONCAT(
                        ROUND(s.entfernung_tour_km::numeric, 2),
                        ' km Luftlinie zum nächsten Tourkunden'
                    )
                END
            )
        ELSE COALESCE(
            NULLIF(
                CONCAT_WS(
                    ' · ',
                    CASE
                        WHEN s.umsatz_vorjahr_ytd > 0
                         AND s.umsatzentwicklung_prozent <= -10
                        THEN CONCAT(
                            'Umsatz ',
                            ROUND(s.umsatzentwicklung_prozent::numeric),
                            ' %'
                        )
                    END,
                    CASE
                        WHEN s.tage_seit_letztem_besuch >= 90
                        THEN CONCAT(
                            'Seit ',
                            s.tage_seit_letztem_besuch,
                            ' Tagen nicht besucht'
                        )
                        WHEN s.letzter_besuch IS NULL
                        THEN 'Letzter Besuch unbekannt'
                    END,
                    CASE
                        WHEN s.besuch_ist IS NOT NULL
                         AND s.besuchsberichte_soll > s.besuch_ist
                        THEN CONCAT(
                            s.besuchsberichte_soll - s.besuch_ist,
                            ' Soll-Besuche offen'
                        )
                    END,
                    CASE
                        WHEN s.score_umsatz >= 0.5
                        THEN 'Hohe Umsatzbedeutung'
                    END,
                    CASE
                        WHEN UPPER(TRIM(s.adr_abc_kunde)) IN ('A', 'B')
                        THEN CONCAT(UPPER(TRIM(s.adr_abc_kunde)), '-Kunde')
                    END,
                    CASE
                        WHEN s.ist_pflichtkategorien_scoring = 1
                         AND s.anzahl_pflichtkategorien_bewertbar > 0
                         AND s.anzahl_pflichtkategorien_abgedeckt IS NOT NULL
                        THEN CONCAT(
                            'Pflichtkategorien: ',
                            s.anzahl_pflichtkategorien_abgedeckt,
                            '/',
                            s.anzahl_pflichtkategorien_bewertbar,
                            ' bedient'
                        )
                    END
                ),
                ''
            ),
            'Geografisch passende Tourergänzung'
        )
    END AS besuchsempfehlung

FROM reporting_tourenplanung.tourenplanung_zyklus z
INNER JOIN reporting_tourenplanung.tourenplanung_tour t
    ON z.planungs_id = t.planungs_id
INNER JOIN stopps s
    ON t.tour_id = s.tour_id
   AND t.planungs_id = s.planungs_id
LEFT JOIN {{ ref('tourenplanung_prioritaet_static') }} k
    ON s.beleg_adress_key = k.beleg_adress_key
   AND z.vertreter_key = k.vertreter_key
LEFT JOIN potenzialkunden_anzahl p
    ON t.tour_id = p.tour_id
   AND t.planungs_id = p.planungs_id
