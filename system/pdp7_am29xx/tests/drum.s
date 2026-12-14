/ Type 24 serial drum: write sector 3 from 1000-1377, read it back to
/ 2000-2377, read the pre-filled sector 10 to 3000-3377 under interrupt,
/ then read sector 777 to memory address 100000 (no memory
/ written). The status words and the drum positions (from the instruction
/ counts) must match SIMH's.
*0
	0
	jmp hand
*100
start go
go,	law -400		/ fill 1000-1377 with 5n+1
	dac cnt
	lac k1000
	dac 10
	cla
fill,	tad k5
	dac i 10
	isz cnt
	jmp fill
	lac k1000		/ write: memory 1000 -> sector 3
	drlw
	law 3
	drss
	drsf
	jmp .-1
	iors
	dac st1
	drsn
	hlt
	lac k2000		/ read: sector 3 -> 2000
	drlr
	law 3
	drss
	drsf
	jmp .-1
	lac k3000		/ read sector 10 under interrupt
	drlr
	law 10
	drss
	ion
w,	lac flag
	sna
	jmp w
	iors
	dac st2
	lac k1e5		/ sector 777 to 100000: nothing reaches memory
	drlr
	law 777
	drss
	drsf
	jmp .-1
	lac k2000		/ drcs: next sector (4) into 2000
	drlr
	drcs
	drsf
	jmp .-1
	drcf
	iors
	dac st3
end,	hlt
hand,	dac sav
	drcf
	isz flag
	lac sav
	jmp i 0		/ interrupts stay off: the rest polls
cnt,	0
k5,	5
k1000,	1000
k2000,	2000
k3000,	3000
k1e5,	100000
flag,	0
sav,	0
st1,	0
st2,	0
st3,	0
