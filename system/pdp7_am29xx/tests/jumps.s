/ control transfer: jmp, jmp i, jms, jms i, cal, cal i, xct (nested), isz loop,
/ sad, autoindex through 10-17
*10
	1777
	2777
*20
	0		/ cal return slot
	jmp i 20
*100
start go
go,	cla cll
	jms sub1
	jms i psub
	cal
	cal i pcal
	law 7
	xct x1		/ xct of lac
	xct x2		/ xct of xct of add
	xct x3		/ xct of jmp
back,	lac cnt
	dac 11		/ autoindex 11 -> 3000
	law -5
	dac n
lp,	lac n
	dac i 11	/ store through autoindex
	isz n
	jmp lp
	lac i 10	/ read 2000
	sad k2000
	skp
	hlt
	lac 10
	sad k2000
	jmp ok1
	hlt
ok1,	jmp i pdone
	hlt
done,	lac i ptab	/ indirect chain is one level
	xor k5
	sma cla
	cma
	snl
	stl
	hlt
sub1,	0
	tad k3
	jmp i sub1
sub2,	0
	tad k3
	jmp i sub2
psub,	sub2
pcal,	sub3
sub3,	0
	add k3
	jmp i sub3
x1,	lac k5
x2,	xct x4
x4,	add k3
x3,	jmp back
cnt,	2777
n,	0
k2000,	2000
k3,	3
k5,	5
pdone,	done
ptab,	ptab2
ptab2,	ptab3
ptab3,	123456
*2000
	2000
