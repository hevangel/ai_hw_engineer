/ paper tape: alphanumeric read (rsa), binary read (rsb, frames without
/ channel 8 are skipped), punch alphanumeric (psa) and binary (psb);
/ every wait loop's poll count is stored for the timing comparison.
*10
	1000
*100
start go
go,	law -3
	dac n
a1,	rsa
	jms wr
	rrb
	dac i 10
	jms punch
	isz n
	jmp a1
	law -2
	dac n
b1,	rsb
	jms wr
	rrb
	dac i 10
	isz n
	jmp b1
	lac k25
	psb
	jms wp
	hlt
wr,	0		/ wait for the reader flag, log the poll count
	dzm c
wr1,	isz c
	rsf
	jmp wr1
	lac c
	dac i 10
	jmp i wr
punch,	0		/ punch AC alphanumeric
	psa
	jms wp
	jmp i punch
wp,	0
	dzm c
wp1,	isz c
	psf
	jmp wp1
	lac c
	dac i 10
	pcf
	jmp i wp
n,	0
c,	0
k25,	252525
