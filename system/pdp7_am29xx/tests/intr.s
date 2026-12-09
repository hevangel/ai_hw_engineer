/ program interrupt from the teleprinter: tls, ion, wait; the handler
/ counts, prints the next character and returns with ion / jmp i 0.
*0
	0
	jmp hand
*100
start go
go,	law -4
	dac cnt
	lac ch
	tls
	ion
wait,	lac cnt
	sza
	jmp wait
	iof
	iors		/ status word with ion off, tto flag up
	dac st
	hlt
hand,	dac sav
	tcf
	isz ch
	lac ch
	isz cnt
	tls
	lac sav
	ion
	jmp i 0
cnt,	0
ch,	101
sav,	0
st,	0
