; Floating-point operators, except moves, zero and save, which are in data.uc with put1 to put3.
; Page numbers refer to 171860-004. Operand 1 can have another type than operand 2. The result of
; ADD, SUB, MUL and DIV is always a temporary real. After a fault R holds the exceptional result.

; Ordinal
        .entry CVT_O_TR 10-38
        DATA  CVT_TR O
        JMP   put2

; Integer
        .entry CVT_I_TR 10-44
        DATA  CVT_TR I
        JMP   put2

; Short real
        .entry ADD_SR 10-46
        DATA  ADD SR
        JMP   put3

        .entry ADD_TR_SR 10-46
        DATA  ADD TR SR
        JMP   put3

        .entry ADD_SR_TR 10-46
        DATA  ADD SR TR
        JMP   put3

        .entry SUB_SR 10-46
        DATA  SUB SR
        JMP   put3

        .entry SUB_TR_SR 10-47
        DATA  SUB TR SR
        JMP   put3

        .entry SUB_SR_TR 10-47
        DATA  SUB SR TR
        JMP   put3

        .entry MUL_SR 10-47
        DATA  MUL SR
        JMP   put3

        .entry MUL_TR_SR 10-47
        DATA  MUL TR SR
        JMP   put3

        .entry MUL_SR_TR 10-48
        DATA  MUL SR TR
        JMP   put3

        .entry DIV_SR 10-48
        DATA  DIV SR
        JMP   put3

        .entry DIV_TR_SR 10-48
        DATA  DIV TR SR
        JMP   put3

        .entry DIV_SR_TR 10-48
        DATA  DIV SR TR
        JMP   put3

        .entry NEG_SR 10-49
        DATA  NEG SR
        JMP   put2

        .entry ABS_SR 10-49
        DATA  ABS SR
        JMP   put2

        .entry EQL_SR 10-49
        DATA  EQL SR
        JMP   put3

        .entry EQZ_SR 10-49
        DATA  EQZ SR
        JMP   put2

        .entry LSS_SR 10-49
        DATA  LSS SR
        JMP   put3

        .entry LEQ_SR 10-50
        DATA  LEQ SR
        JMP   put3

        .entry PTV_SR 10-50
        DATA  PTV SR
        JMP   put2

        .entry NTV_SR 10-50
        DATA  NTV SR
        JMP   put2

        .entry CVT_SR_TR 10-50
        DATA  CVT_TR SR
        JMP   put2

; Real
        .entry ADD_R 10-52
        DATA  ADD R
        JMP   put3

        .entry ADD_TR_R 10-52
        DATA  ADD TR R
        JMP   put3

        .entry ADD_R_TR 10-52
        DATA  ADD R TR
        JMP   put3

        .entry SUB_R 10-52
        DATA  SUB R
        JMP   put3

        .entry SUB_TR_R 10-53
        DATA  SUB TR R
        JMP   put3

        .entry SUB_R_TR 10-53
        DATA  SUB R TR
        JMP   put3

        .entry MUL_R 10-53
        DATA  MUL R
        JMP   put3

        .entry MUL_TR_R 10-53
        DATA  MUL TR R
        JMP   put3

        .entry MUL_R_TR 10-54
        DATA  MUL R TR
        JMP   put3

        .entry DIV_R 10-54
        DATA  DIV R
        JMP   put3

        .entry DIV_TR_R 10-54
        DATA  DIV TR R
        JMP   put3

        .entry DIV_R_TR 10-54
        DATA  DIV R TR
        JMP   put3

        .entry NEG_R 10-55
        DATA  NEG R
        JMP   put2

        .entry ABS_R 10-55
        DATA  ABS R
        JMP   put2

        .entry EQL_R 10-55
        DATA  EQL R
        JMP   put3

        .entry EQZ_R 10-55
        DATA  EQZ R
        JMP   put2

        .entry LSS_R 10-55
        DATA  LSS R
        JMP   put3

        .entry LEQ_R 10-56
        DATA  LEQ R
        JMP   put3

        .entry PTV_R 10-56
        DATA  PTV R
        JMP   put2

        .entry NTV_R 10-56
        DATA  NTV R
        JMP   put2

        .entry CVT_R_TR 10-56
        DATA  CVT_TR R
        JMP   put2

; Temporary real
        .entry ADD_TR 10-58
        DATA  ADD TR
        JMP   put3

        .entry SUB_TR 10-58
        DATA  SUB TR
        JMP   put3

        .entry MUL_TR 10-58
        DATA  MUL TR
        JMP   put3

        .entry DIV_TR 10-58
        DATA  DIV TR
        JMP   put3

        .entry REM_TR 10-59
        DATA  REM TR
        JMP   put3

        .entry NEG_TR 10-59
        DATA  NEG TR
        JMP   put2

        .entry SQT_TR 10-59
        DATA  SQT TR
        JMP   put2

        .entry ABS_TR 10-59
        DATA  ABS TR
        JMP   put2

        .entry EQL_TR 10-60
        DATA  EQL TR
        JMP   put3

        .entry EQZ_TR 10-60
        DATA  EQZ TR
        JMP   put2

        .entry LSS_TR 10-60
        DATA  LSS TR
        JMP   put3

        .entry LEQ_TR 10-60
        DATA  LEQ TR
        JMP   put3

        .entry PTV_TR 10-61
        DATA  PTV TR
        JMP   put2

        .entry NTV_TR 10-61
        DATA  NTV TR
        JMP   put2

        .entry CVT_TR_O 10-61
        DATA  CVT_O TR
        JMP   put2

        .entry CVT_TR_I 10-61
        DATA  CVT_I TR
        JMP   put2

        .entry CVT_TR_SR 10-62
        DATA  CVT_SR TR
        JMP   put2

        .entry CVT_TR_R 10-62
        DATA  CVT_R TR
        JMP   put2
