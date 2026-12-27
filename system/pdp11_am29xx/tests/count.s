; Console test program: count in R0 forever.
        . = 1000
START:  INC     R0
        BR      START
        .end    START
