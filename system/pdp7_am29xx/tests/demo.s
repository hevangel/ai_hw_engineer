/ panel demonstration: banner, a table of squares computed with the EAE
/ (mul) printed in octal, then a keyboard echo loop.
*10
	0
*100
start go
go,	law msg-1
	dac 10
	jms puts
	law -12
	dac n
	dzm k
sq,	isz k
	lac k
	dac k2
	mul 22		/ 18 steps
	k2,	0
	lacq
	dac v
	lac k
	jms pnum
	law 75		/ '='
	jms putc
	lac v
	jms pnum
	law 215
	jms putc
	law 212
	jms putc
	isz n
	jmp sq
	law msg2-1
	dac 10
	jms puts
echo,	ksf
	jmp echo
	krb
	jms putc
	jmp echo
k,	0
n,	0
v,	0
puts,	0		/ print the string at 10+1 .. 0
pu1,	lac i 10
	sna
	jmp i puts
	jms putc
	jmp pu1
putc,	0		/ print AC
	tls
pc1,	tsf
	jmp pc1
	tcf
	jmp i putc
pnum,	0		/ print AC as six octal digits
	lmq
	law -6
	dac cnt
pn1,	cla
	llss 3
	tad zero
	jms putc
	isz cnt
	jmp pn1
	jmp i pnum
cnt,	0
zero,	260
msg,
	215
	212
	320
	304
	320
	255
	267
	240
	317
	316
	240
	265
	240
	330
	240
	301
	315
	262
	271
	260
	261
	240
	253
	240
	301
	315
	262
	271
	261
	260
	215
	212
	323
	321
	325
	301
	322
	305
	323
	240
	302
	331
	240
	305
	301
	305
	240
	315
	325
	314
	272
	215
	212
	0
msg2,
	324
	331
	320
	305
	240
	317
	316
	240
	324
	310
	305
	240
	313
	305
	331
	302
	317
	301
	322
	304
	272
	215
	212
	0
