/ extend mode: eem, 15-bit indirect pointers, cal in extend mode, sem,
/ lem, emir with an indirect jmp leaving extend mode, and the interrupt
/ word saving the extend-mode bit.
*20
	0
	jmp i 20
*100
start go
go,	sem
	skp
	hlt
	eem
	sem
	hlt
	jmp i far		/ 15-bit pointer: field 1
back,	cal
	lac 20
	dac r1		/ extend bit (bit 16) saved by cal
	lem
	sem
	skp
	hlt
	jms sub
	eem
	emir
	jmp i near	/ pointer bit 16 clear: leave extend mode
ret,	sem
	skp
	hlt
	eem
	lac i far2	/ 15-bit indirect data reference into field 1
	dac r2
	lem
	lac i lofar	/ 13-bit indirect: stays in field 0
	dac r3
	hlt
sub,	0
	jmp i sub
far,	20200
far2,	20300
lofar,	20300
near,	ret
r1,	0
r2,	0
r3,	0
*300
	300
*20200
	lac i 20210	/ field-relative indirect: 13-bit pointer inside field 1
	jms i ptr1
	jmp i pback
ptr1,	20220
pback,	back
*20210
	20300
*20220
	0
	jmp i 20220
*20300
	77
