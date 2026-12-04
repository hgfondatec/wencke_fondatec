{{ config(
    materialized = 'table',
    schema = 'wencke'
) }}


WITH sortimentpreise AS (
   SELECT 
        mandant as mandant,
        stu_objekt as artikel,
        stu_kunde as adr_nr,
        stu_gueltig_ab as gueltig_ab,
        stu_gueltig_bis as gueltig_bis,
        stu_stuetzungswert as stuetungswert,
        stu_vk_preisliste as l_sonder_ek,
        stu_art_preisaenderung as art_stuetzung,
        stu_fap_aktuell as fap_aktuell,
        stu_naturalrabatt as naturalrabatt,
        stu_kew as kew,
        stu_sonder_ek as sonder_ek,
        stu_kunde_vk as kunde_vk,
        stu_rohertrag_prozent as rohertrag_marge,
        stu_vk_listenpreis as l_preis,
        stu_vk_listenpreis_abweichung as rabatt_plus_minus,
        stu_preisaenderung_einheit as rabatt_zeichen,
        stu_aktiv as satz_aktiv

        FROM {{ source('raw', 'wencke_lv_stuetzungen') }}
)

SELECT *
FROM sortimentpreise