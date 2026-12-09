/ extended arithmetic element: signed/unsigned multiply and divide, divide
/ overflow, normalize (including zero: 64 shifts), long shifts by 0, 18,
/ 36 and 63, and the setup group (lacq, lacs/osc, lmq, abs, gsm, clq, cmq).
*10
	3000
*100
start go
go,	lac k1
	lmq
	lac k2
	muls
	5
	jms save
	law -7
	lmq
	cla
	mul
	777777
	jms save
	lac k3
	lmq
	cla
	div
	1
	jms save		/ overflow? no: AC=0 < 1
	lac k2
	lmq
	lac k2
	div
	3		/ overflow: AC >= divisor
	jms save
	lac k4
	lmq
	cla
	idivs
	k5,	7
	jms save
	law -1234
	lmq
	law 12
	idiv
	-5
	jms save
	cla clq
	norm
	jms save
	lacs
	jms save
	law 1
	lmq
	cla
	norms
	jms save
	lacs
	jms save
	lac k2
	lmq
	lac k3
	lrs 0
	jms save
	lrs 22
	jms save
	lac k3
	lrss 44
	jms save
	lac k3
	stl
	lrs 77
	jms save
	lac k3
	lls 44
	jms save
	lac k3
	alss 77
	jms save
	lac k3
	als 21
	jms save
	law -5
	abs
	jms save
	law -5
	gsm
	jms save
	lacq
	cmq
	jms save
	omq
	jms save
	osc
	jms save
	hlt
save,	0
	dac i 10
	lacq
	dac i 10
	lacs
	dac i 10
	jmp i save
k1,	123456
k2,	-12345
k3,	654321
k4,	1234
