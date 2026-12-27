/ keyboard: read three characters with ksf/krb, echo each with tls, store
/ them at 1000-1002, then halt.
*10
	777
*100
start go
go,	law -3
	dac n
lp,	ksf
	jmp lp
	krb
	dac i 10
	tls
w,	tsf
	jmp w
	tcf
	isz n
	jmp lp
	hlt
n,	0
