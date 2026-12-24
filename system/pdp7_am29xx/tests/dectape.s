/ Type 550 DECtape on unit 1: forward search to block 20, write 256 words,
/ stop; reverse search logging ten block numbers; turn around and read-all
/ forward, logging status and data words; stop; search block 20 again and
/ read it (data words, then the checksum with block end). Then a forward
/ search under interrupt, a move stopped by CAF, MMRS+MMLC in one IOT, IORS and MMEF. Compared with
/ SIMH instruction by instruction, with the tape image (oracle.py --dt).
/ Control word: unit<15:12>, go<5>, reverse<4>, function<2:0> (1 search,
/ 2 read, 3 write, 5 read all).
*0
	0
	jmp hand
*100
start main
main,	law -400		/ pattern at 1000-1377: 1001n+7
	dac cnt
	lac k777
	dac 10
	lac k7
fill,	dac i 10
	tad k1001
	isz cnt
	jmp fill
	lac unit
	mmse
	lac csrch
	mmlc
s1,	jms poll		/ AC = status after a flag
	mmrd			/ block number
	sad target
	jmp found
	jmp s1
found,	lac cwrit		/ switch to write while at speed
	mmlc
w1,	jms poll
	and befm
	sza
	jmp wdone
	lac i wptr
	mmwr
	isz wptr
	jmp w1
wdone,	lac cstop
	mmlc
	jms stop
	lac crsrch		/ reverse search: log ten block numbers
	mmlc
r1,	jms poll
	mmrd
	dac i lptr
	isz lptr
	lac lptr
	sad lend
	jmp rdone
	jmp r1
rdone,	lac crall		/ forward read all (decelerates and turns)
	mmlc
a1,	jms poll
	dac i rptr		/ status word
	isz rptr
	mmrd
	dac i rptr		/ data word
	isz rptr
	lac rptr
	sad rend
	jmp adone
	jmp a1
adone,	lac cstop
	mmlc
	jms stop
	lac csrch		/ search forward to block 20 and read it back
	mmlc
b1,	jms poll
	mmrd
	sad target
	jmp bfound
	jmp b1
bfound,	lac cread
	mmlc
c1,	jms poll		/ data flag per word, block end with the checksum
	dac t
	mmrd
	dac i bptr
	isz bptr
	lac t
	and befm
	sza
	jmp c2
	jmp c1
c2,	lac cstop
	mmlc
	jms stop
	lac csrch		/ search forward under interrupt
	mmlc
	ion
iw,	lac iflag
	sna
	jmp iw
	lac cstop
	mmlc
	jms stop
	lac cmove		/ move forward, then CAF: the tape decelerates
	mmlc
	law -1000
	dac cnt
	isz cnt
	jmp .-1
	caf
	mmrs
	dac st1			/ status B cleared, unit 0 selected
	lac unit
	mmse
	jms stop
	lac cstop
	707606			/ MMRS+MMLC: control from the status just read
	dac st2
	iors
	dac st3
	mmef
	skp
	hlt
end,	hlt
hand,	dac sav		/ interrupts stay off after the first
	mmrd
	dac iblk
	isz iflag
	lac sav
	jmp i 0
/ poll: wait for data flag, block end or error; AC = status (halt on error)
poll,	0
p1,	mmrs
	dac t
	and errm
	sza
	hlt
	lac t
	sma			/ data flag (bit 0)?
	jmp p2
	jmp i poll
p2,	and befm
	sza
	jmp i poll
	jmp p1
/ stop: wait until go clears
stop,	0
st,	mmrs
	and gom
	sza
	jmp st
	jmp i stop
unit,	10000
csrch,	10041
cwrit,	10043
cstop,	10000
crsrch,	10061
crall,	10045
cread,	10042
cmove,	10040
target,	20
t,	0
cnt,	0
k7,	7
k777,	777
k1001,	1001
befm,	200000
errm,	100000
gom,	4000
wptr,	1000
lptr,	3000
lend,	3012
rptr,	4000
rend,	5300
bptr,	6000
iflag,	0
iblk,	0
sav,	0
st1,	0
st2,	0
st3,	0
