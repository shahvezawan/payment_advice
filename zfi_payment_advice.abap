REPORT zfi_payment_advice
  NO STANDARD PAGE HEADING.

*--------------------------------------------------------------------
* Selection screen
*--------------------------------------------------------------------
PARAMETERS:
  p_rbukrs TYPE acdoca-rbukrs OBLIGATORY,   "Company Code
  p_belnr  TYPE acdoca-belnr  OBLIGATORY,   "Document Number
  p_gjahr  TYPE acdoca-gjahr  OBLIGATORY.   "Fiscal Year

*--------------------------------------------------------------------
* Types
*--------------------------------------------------------------------
TYPES: BEGIN OF ty_result,
         lifnr               TYPE acdoca-lifnr,
         beneficiary_account TYPE but0bk-bankn,
         iban                TYPE but0bk-iban,
         beneficiary_name    TYPE string,
         tax_amount          TYPE with_item-wt_qbshb,
         amount              TYPE acdoca-hsl,
       END OF ty_result.

TYPES: BEGIN OF ty_acdoca_sum,
         lifnr   TYPE acdoca-lifnr,
         belnr   TYPE acdoca-belnr,
         sum_hsl TYPE acdoca-hsl,
       END OF ty_acdoca_sum.

TYPES: BEGIN OF ty_tax_sum,
         lifnr    TYPE with_item-wt_acco,
         sum_tax  TYPE with_item-wt_qbshb,
       END OF ty_tax_sum.

*--------------------------------------------------------------------
* Data
*--------------------------------------------------------------------
DATA: it_result       TYPE TABLE OF ty_result,
      wa_result       TYPE ty_result,
      it_acdoca_sum   TYPE TABLE OF ty_acdoca_sum,
      wa_acdoca_sum   TYPE ty_acdoca_sum,
      it_tax_sum      TYPE TABLE OF ty_tax_sum,
      wa_tax_sum      TYPE ty_tax_sum,
      wa_but0bk       TYPE but0bk,
      wa_lfa1         TYPE lfa1.

*--------------------------------------------------------------------
* Start-of-selection
*--------------------------------------------------------------------
START-OF-SELECTION.
  PERFORM fetch_acdoca_sums.
  PERFORM fetch_tax_sums.
  PERFORM build_result_table.
  PERFORM display_alv.

*--------------------------------------------------------------------
* Fetch vendor totals from ACDOCA
*--------------------------------------------------------------------
FORM fetch_acdoca_sums.
  SELECT lifnr,
         belnr,
         SUM( hsl ) AS sum_hsl
    FROM acdoca
   WHERE belnr  = @p_belnr
     AND rbukrs = @p_rbukrs
     AND gjahr  = @p_gjahr
     AND koart  = 'K'
   GROUP BY lifnr, belnr
   INTO TABLE @it_acdoca_sum.

  IF sy-subrc <> 0 OR it_acdoca_sum IS INITIAL.
    MESSAGE 'No vendor lines (KOART = K) found in ACDOCA for selection.' TYPE 'I'.
  ENDIF.
ENDFORM.

*--------------------------------------------------------------------
* Fetch tax amounts from WITH_ITEM
*--------------------------------------------------------------------
FORM fetch_tax_sums.
  CLEAR it_tax_sum.

  LOOP AT it_acdoca_sum INTO wa_acdoca_sum.
    CLEAR wa_tax_sum.

    SELECT SUM( wt_qbshb )
      INTO @wa_tax_sum-sum_tax
      FROM with_item
     WHERE bukrs    = @p_rbukrs
       AND gjahr    = @p_gjahr
       AND augbl    = @wa_acdoca_sum-belnr
       AND wt_acco  = @wa_acdoca_sum-lifnr
       AND belnr   <> @wa_acdoca_sum-belnr.

    IF sy-subrc = 0.
      wa_tax_sum-lifnr = wa_acdoca_sum-lifnr.
      APPEND wa_tax_sum TO it_tax_sum.
    ENDIF.
  ENDLOOP.
ENDFORM.

*--------------------------------------------------------------------
* Build result table
*--------------------------------------------------------------------
FORM build_result_table.
  DATA: lv_tabkey TYPE tiban-tabkey.
  CLEAR it_result.

  LOOP AT it_acdoca_sum INTO wa_acdoca_sum.
    CLEAR: wa_result, wa_but0bk, wa_lfa1, wa_tax_sum, lv_tabkey.

    wa_result-lifnr = wa_acdoca_sum-lifnr.

    " Find tax
    READ TABLE it_tax_sum INTO wa_tax_sum WITH KEY lifnr = wa_acdoca_sum-lifnr.
    wa_result-tax_amount = COND #( WHEN sy-subrc = 0 THEN wa_tax_sum-sum_tax ELSE 0 ).

    " Net amount
    wa_result-amount = wa_acdoca_sum-sum_hsl + wa_result-tax_amount.

    "------------------------------------------------------------
    " Get Bank Account from BUT0BK and IBAN from TIBAN
    "------------------------------------------------------------
    SELECT SINGLE bankn, bkvid
      FROM but0bk
     WHERE partner = @wa_acdoca_sum-lifnr
      INTO ( @wa_but0bk-bankn, @wa_but0bk-bkvid ).

    IF sy-subrc = 0.
      wa_result-beneficiary_account = wa_but0bk-bankn.

      " Logic: Concat PARTNER and BKVID -> TIBAN-TABKEY where TABNAME = 'BUT0BK'
      lv_tabkey = |{ wa_acdoca_sum-lifnr }{ wa_but0bk-bkvid }|.

      SELECT SINGLE iban
        FROM tiban
       WHERE tabname = 'BUT0BK'
         AND tabkey  = @lv_tabkey
        INTO @wa_result-iban.
    ENDIF.

    " Get Vendor Name from LFA1
    SELECT SINGLE name1, name2, name3, name4
      FROM lfa1
     WHERE lifnr = @wa_acdoca_sum-lifnr
      INTO ( @wa_lfa1-name1, @wa_lfa1-name2, @wa_lfa1-name3, @wa_lfa1-name4 ).

    CONCATENATE wa_lfa1-name1 wa_lfa1-name2 wa_lfa1-name3 wa_lfa1-name4
      INTO wa_result-beneficiary_name SEPARATED BY space.
    CONDENSE wa_result-beneficiary_name.

    APPEND wa_result TO it_result.
  ENDLOOP.

  IF it_result IS INITIAL.
    MESSAGE 'No result rows to display.' TYPE 'I'.
  ENDIF.
ENDFORM.

*--------------------------------------------------------------------
* Display ALV
*--------------------------------------------------------------------
FORM display_alv.
  DATA: gr_salv        TYPE REF TO cl_salv_table,
        gr_cols        TYPE REF TO cl_salv_columns_table,
        gr_functions   TYPE REF TO cl_salv_functions_list.

  TRY.
      cl_salv_table=>factory(
        IMPORTING
          r_salv_table = gr_salv
        CHANGING
          t_table      = it_result ).

      gr_cols = gr_salv->get_columns( ).

      TRY.
          DATA(lv_col1) = gr_cols->get_column( 'BENEFICIARY_ACCOUNT' ).
          lv_col1->set_long_text( |Beneficiary Account| ).
        CATCH cx_salv_not_found.
      ENDTRY.

      TRY.
          DATA(lv_col2) = gr_cols->get_column( 'BENEFICIARY_NAME' ).
          lv_col2->set_long_text( |Beneficiary Name| ).
        CATCH cx_salv_not_found.
      ENDTRY.

      TRY.
          DATA(lv_col3) = gr_cols->get_column( 'IBAN' ).
          lv_col3->set_short_text( |IBAN| ).
        CATCH cx_salv_not_found.
      ENDTRY.

      TRY.
          DATA(lv_col4) = gr_cols->get_column( 'TAX_AMOUNT' ).
          lv_col4->set_long_text( |Withholding Tax| ).
          lv_col4->set_alignment( if_salv_c_alignment=>right ).
        CATCH cx_salv_not_found.
      ENDTRY.

      TRY.
          DATA(lv_col5) = gr_cols->get_column( 'AMOUNT' ).
          lv_col5->set_short_text( |Net Amount| ).
          lv_col5->set_medium_text( |Net Amount| ).
          lv_col5->set_long_text( |Net Amount| ).
          lv_col5->set_alignment( if_salv_c_alignment=>right ).
        CATCH cx_salv_not_found.
      ENDTRY.

      gr_functions = gr_salv->get_functions( ).
      gr_functions->set_all( abap_true ).

      gr_salv->display( ).

    CATCH cx_salv_msg INTO DATA(lx_salv).
      MESSAGE lx_salv->get_text( ) TYPE 'E'.
  ENDTRY.
ENDFORM.
