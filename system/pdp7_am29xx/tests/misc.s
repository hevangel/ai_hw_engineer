/ console switches (oas/las), caf, the device-33 skips, xct of a skip and of
/ a jms, and an interrupt held off for one instruction after ion.
*0
	0
	jmp hand
*10
	4000
*100
start go
go,	las
	dac i 10
	cla oas cma
	dac i 10
	law 101
	tls
	dzm c
w1,	isz c
	tsf
	jmp w1
	caf		/ clears the teleprinter flag
	tsf
	skp
	hlt
	703301		/ skip always
	hlt
	703341		/ skip always
	hlt
	cla
	xct xsz		/ skips the next word
	hlt
	xct xjms
	ion
	law 101
	tls
w2,	jmp w2
hand,	dac i 10
	lac 0
	dac i 10
	hlt
sub,	0
	lac c
	dac i 10
	jmp i sub
xsz,	sza
xjms,	jms sub
c,	0
