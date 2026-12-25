; Branches [171860-004 pp.7-22, 7-23, 10-65, 10-66]. TARGET is formed from the branch reference before
; the routine starts. Replacing the IP checks the new value; the instruction faults if it cannot be used.

        .entry BR 10-65 flow
branch: RDS   W4 TARGET
        WRS   W4 IP
        END

        .entry BR_T 10-65 read flow
        GET   W0 1
        TBIT  W0 0                      ; only bit 0 of the boolean counts
        BC    T branch
        END

        .entry BR_F 10-65 read flow
        GET   W0 1
        TBIT  W0 0
        BC    F branch
        END

        .entry BR_INDIRECT 10-66 read flow
        GET   W0 1
        WRS   W0 IP
        END
