; Data operators of characters, ordinals and integers, and the moves of the other types.
; Page numbers refer to 171860-004. At entry the source operands are in A and B and the address of the
; destination is formed. DATA works on the type of the operands; for a conversion that is the source.

; Common ends: operand n := R.
put1:   PUTR  1
        END
put2:   PUTR  2
        END
put3:   PUTR  3
        END

; Character
        .entry MOV_C 10-15
        DATA  MOV C
        JMP   put2

        .entry ZRO_C 10-15
        DATA  ZRO C
        JMP   put1

        .entry ONE_C 10-15
        DATA  ONE C
        JMP   put1

        .entry SAV_C 10-15
        TOPR  1
        JMP   put1

        .entry AND_C 10-16
        DATA  AND C
        JMP   put3

        .entry IOR_C 10-16
        DATA  IOR C
        JMP   put3

        .entry XOR_C 10-16
        DATA  XOR C
        JMP   put3

        .entry EQV_C 10-16
        DATA  EQV C
        JMP   put3

        .entry NOT_C 10-17
        DATA  NOT C
        JMP   put2

        .entry ADD_C 10-17
        DATA  ADD C
        JMP   put3

        .entry SUB_C 10-17
        DATA  SUB C
        JMP   put3

        .entry INC_C 10-17
        DATA  INC C
        JMP   put2

        .entry DEC_C 10-17
        DATA  DEC C
        JMP   put2

        .entry EQL_C 10-18
        DATA  EQL C
        JMP   put3

        .entry NEQ_C 10-18
        DATA  NEQ C
        JMP   put3

        .entry EQZ_C 10-18
        DATA  EQZ C
        JMP   put2

        .entry NEZ_C 10-18
        DATA  NEZ C
        JMP   put2

        .entry LSS_C 10-19
        DATA  LSS C
        JMP   put3

        .entry LEQ_C 10-19
        DATA  LEQ C
        JMP   put3

        .entry CVT_C_SO 10-19
        DATA  CVT_SO C
        JMP   put2

        .entry CVT_C_I 10-19
        DATA  CVT_I C
        JMP   put2

; Short ordinal
        .entry MOV_SO 10-20
        .entry MOV_SI 10-26
        DATA  MOV SO
        JMP   put2

        .entry ZRO_SO 10-20
        .entry ZRO_SI 10-26
        DATA  ZRO SO
        JMP   put1

        .entry ONE_SO 10-20
        .entry ONE_SI 10-26
        DATA  ONE SO
        JMP   put1

        .entry SAV_SO 10-20
        .entry SAV_SI 10-26
        TOPR  1
        JMP   put1

        .entry AND_SO 10-21
        DATA  AND SO
        JMP   put3

        .entry IOR_SO 10-21
        DATA  IOR SO
        JMP   put3

        .entry XOR_SO 10-21
        DATA  XOR SO
        JMP   put3

        .entry EQV_SO 10-21
        DATA  EQV SO
        JMP   put3

        .entry NOT_SO 10-22
        DATA  NOT SO
        JMP   put2

        .entry EXT_SO 10-22
        DATA  EXT SO
        JMP   put3

        .entry INS_SO 10-22 modify
        GETR  3                       ; the value that receives the field
        DATA  INS SO
        JMP   put3

        .entry SIG_SO 10-22
        DATA  SIG SO
        JMP   put2

        .entry ADD_SO 10-23
        DATA  ADD SO
        JMP   put3

        .entry SUB_SO 10-23
        DATA  SUB SO
        JMP   put3

        .entry INC_SO 10-23
        DATA  INC SO
        JMP   put2

        .entry DEC_SO 10-23
        DATA  DEC SO
        JMP   put2

        .entry MUL_SO 10-23
        DATA  MUL SO
        JMP   put3

        .entry DIV_SO 10-24
        DATA  DIV SO
        JMP   put3

        .entry REM_SO 10-24
        DATA  REM SO
        JMP   put3

        .entry EQL_SO 10-24
        .entry EQL_SI 10-28
        DATA  EQL SO
        JMP   put3

        .entry NEQ_SO 10-24
        .entry NEQ_SI 10-29
        DATA  NEQ SO
        JMP   put3

        .entry EQZ_SO 10-24
        .entry EQZ_SI 10-29
        DATA  EQZ SO
        JMP   put2

        .entry NEZ_SO 10-25
        .entry NEZ_SI 10-29
        DATA  NEZ SO
        JMP   put2

        .entry LSS_SO 10-25
        DATA  LSS SO
        JMP   put3

        .entry LEQ_SO 10-25
        DATA  LEQ SO
        JMP   put3

        .entry CVT_SO_I 10-25
        DATA  CVT_I SO
        JMP   put2

; Short integer
        .entry ADD_SI 10-27
        DATA  ADD SI
        JMP   put3

        .entry SUB_SI 10-27
        DATA  SUB SI
        JMP   put3

        .entry INC_SI 10-27
        DATA  INC SI
        JMP   put2

        .entry DEC_SI 10-27
        DATA  DEC SI
        JMP   put2

        .entry NEG_SI 10-27
        DATA  NEG SI
        JMP   put2

        .entry MUL_SI 10-28
        DATA  MUL SI
        JMP   put3

        .entry DIV_SI 10-28
        DATA  DIV SI
        JMP   put3

        .entry REM_SI 10-28
        DATA  REM SI
        JMP   put3

        .entry LSS_SI 10-29
        DATA  LSS SI
        JMP   put3

        .entry LEQ_SI 10-30
        DATA  LEQ SI
        JMP   put3

        .entry PTV_SI 10-30
        DATA  PTV SI
        JMP   put2

        .entry NTV_SI 10-30
        DATA  NTV SI
        JMP   put2

        .entry MIR_SI 10-30
        DATA  MIR SI
        JMP   put3

        .entry CVT_SI_I 10-31
        DATA  CVT_I SI
        JMP   put2

; Ordinal
        .entry MOV_O 10-32
        .entry MOV_I 10-39
        .entry MOV_SR 10-45
        DATA  MOV O
        JMP   put2

        .entry ZRO_O 10-32
        .entry ZRO_I 10-39
        .entry ZRO_SR 10-45
        DATA  ZRO O
        JMP   put1

        .entry ONE_O 10-32
        .entry ONE_I 10-39
        DATA  ONE O
        JMP   put1

        .entry SAV_O 10-32
        .entry SAV_I 10-39
        .entry SAV_SR 10-45
        TOPR  1
        JMP   put1

        .entry AND_O 10-33
        DATA  AND O
        JMP   put3

        .entry IOR_O 10-33
        DATA  IOR O
        JMP   put3

        .entry XOR_O 10-33
        DATA  XOR O
        JMP   put3

        .entry EQV_O 10-33
        DATA  EQV O
        JMP   put3

        .entry NOT_O 10-34
        DATA  NOT O
        JMP   put2

        .entry EXT_O 10-34
        DATA  EXT O
        JMP   put3

        .entry INS_O 10-34 modify
        GETR  3                       ; the value that receives the field
        DATA  INS O
        JMP   put3

        .entry SIG_O 10-34
        DATA  SIG O
        JMP   put2

        .entry ADD_O 10-34
        DATA  ADD O
        JMP   put3

        .entry SUB_O 10-35
        DATA  SUB O
        JMP   put3

        .entry INC_O 10-35
        DATA  INC O
        JMP   put2

        .entry DEC_O 10-35
        DATA  DEC O
        JMP   put2

        .entry MUL_O 10-35
        DATA  MUL O
        JMP   put3

        .entry DIV_O 10-35
        DATA  DIV O
        JMP   put3

        .entry REM_O 10-36
        DATA  REM O
        JMP   put3

        .entry IDX_O 10-36
        DATA  IDX O
        JMP   put3

        .entry EQL_O 10-37
        .entry EQL_I 10-41
        DATA  EQL O
        JMP   put3

        .entry NEQ_O 10-37
        .entry NEQ_I 10-42
        DATA  NEQ O
        JMP   put3

        .entry EQZ_O 10-37
        .entry EQZ_I 10-42
        DATA  EQZ O
        JMP   put2

        .entry NEZ_O 10-37
        .entry NEZ_I 10-42
        DATA  NEZ O
        JMP   put2

        .entry LSS_O 10-38
        DATA  LSS O
        JMP   put3

        .entry LEQ_O 10-38
        DATA  LEQ O
        JMP   put3

        .entry CVT_O_I 10-38
        .entry CVT_I_O 10-44
        DATA  CVT_I O
        JMP   put2

; Integer
        .entry ADD_I 10-40
        DATA  ADD I
        JMP   put3

        .entry SUB_I 10-40
        DATA  SUB I
        JMP   put3

        .entry INC_I 10-40
        DATA  INC I
        JMP   put2

        .entry DEC_I 10-40
        DATA  DEC I
        JMP   put2

        .entry NEG_I 10-40
        DATA  NEG I
        JMP   put2

        .entry MUL_I 10-41
        DATA  MUL I
        JMP   put3

        .entry DIV_I 10-41
        DATA  DIV I
        JMP   put3

        .entry REM_I 10-41
        DATA  REM I
        JMP   put3

        .entry LSS_I 10-42
        DATA  LSS I
        JMP   put3

        .entry LEQ_I 10-43
        DATA  LEQ I
        JMP   put3

        .entry PTV_I 10-43
        DATA  PTV I
        JMP   put2

        .entry NTV_I 10-43
        DATA  NTV I
        JMP   put2

        .entry MIR_I 10-43
        DATA  MIR I
        JMP   put3

        .entry CVT_I_C 10-44
        DATA  CVT_C I
        JMP   put2

        .entry CVT_I_SO 10-44
        DATA  CVT_SO I
        JMP   put2

        .entry CVT_I_SI 10-44
        DATA  CVT_SI I
        JMP   put2

; Real
        .entry MOV_R 10-51
        DATA  MOV R
        JMP   put2

        .entry ZRO_R 10-51
        DATA  ZRO R
        JMP   put1

        .entry SAV_R 10-51
        TOPR  1
        JMP   put1

; Temporary real
        .entry MOV_TR 10-57
        DATA  MOV TR
        JMP   put2

        .entry ZRO_TR 10-57
        DATA  ZRO TR
        JMP   put1

        .entry SAV_TR 10-57
        TOPR  1
        JMP   put1
