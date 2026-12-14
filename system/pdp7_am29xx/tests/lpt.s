/ Type 647 line printer: LPCB and its 1000-instruction initialisation,
/ loads of three, two and one characters, print only, space only, print and
/ space under interrupt, an LPCB that cancels a pending print, LPSE and IORS.
/ The printed file must match SIMH's byte for byte.
*0
	0
	jmp hand
*100
start go
go,	iors
	dac st0
	lpcb
	lpsf
	jmp .-1
	iors
	dac st1
	lac w1		/ HEL
	lpld
	lac w2		/ LO
	lpl2
	lac w3		/ ,
	lpl1
	lpsf
	hlt
	lpcf
	cla		/ print only
	lppb
	lpsf
	jmp .-1
	lac w4		/ WOR
	lpld
	lac w5		/ LD
	lpl2
	law 2		/ space only, three lines
	lpls
	lpsf
	jmp .-1
	lpcf
	law 7		/ print and space (form feed) under interrupt
	lpps
	ion
w,	lac flag
	sna
	jmp w
	lac w1
	lpld
	cla
	lpps		/ print and space one line ...
	lpcb		/ ... cancelled: only the initialisation runs
	lpsf
	jmp .-1
	lac w4
	lpld
	cla
	lpps
	lpsf
	jmp .-1
	lpef		/ LPSE: skip on error
	skp
	hlt
	iors
	dac st2
end,	hlt
hand,	dac sav
	lpcf
	isz flag
	lac sav
	jmp i 0
w1,	100514
w2,	001417
w3,	000054
w4,	271722
w5,	001404
flag,	0
sav,	0
st0,	0
st1,	0
st2,	0
