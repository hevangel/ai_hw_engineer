/ Type 550 DECtape with several drives (oracle.py --dtunits 1035
/ --dtlock 3): drive 1 writes block 5 and, while it decelerates, drive 0
/ (unit field 8) writes block 7; drive 1 then reads block 5 back. Drive 3
/ is write locked (write gives a select error, search works), drive 4 has
/ no tape and unit field 0 is no drive (select errors). Drive 5 searches,
/ reverses and is deselected at speed: it runs off the reel, and as it is
/ selected again by then it reports a select error, and later commands
/ find it unattached. Finally drive 0 is deselected while accelerating
/ (bound for the end of the tape) and a CAF stops drives 0 and 1.
/ Compared with SIMH instruction by instruction and with the tape images.
/ Control word (MMLC): go<5>, reverse<4>, function<2:0>; MMSE: unit<15:12>.
*100
start main
main,	law -400		/ pattern A at 1000-1377: 1001n+7
	dac cnt
	lac k777
	dac 10
	lac k7
fa,	dac i 10
	tad k1001
	isz cnt
	jmp fa
	law -400		/ pattern B at 1400-1777: 2003n+11
	dac cnt
	lac k1377
	dac 10
	lac k11
fb,	dac i 10
	tad k2003
	isz cnt
	jmp fb
/ drive 1: block 5 <- pattern A, then stop without waiting
	lac u1
	mmse
	lac csrch
	mmlc
	lac k5
	jms find
	lac pa
	jms wblk
	lac cstop
	mmlc
/ drive 0 (field 8): block 7 <- pattern B while drive 1 decelerates
	lac u0
	mmse
	lac csrch
	mmlc
	lac k7
	jms find
	lac pb
	jms wblk
	lac cstop
	mmlc
	jms stop
/ drive 1: reverse to block 1, forward to block 5, read it into 2000
	lac u1
	mmse
	jms stop
	lac crsrch
	mmlc
	lac k1
	jms find
	lac csrch
	mmlc
	lac k5
	jms find
	lac cread
	mmlc
	lac pr
	dac ptr
rb,	jms poll		/ data flag per word, block end with the checksum
	dac t
	mmrd
	dac i ptr
	isz ptr
	lac t
	and befm
	sna
	jmp rb
	lac cstop
	mmlc
/ drive 3 (write locked): write is a select error, search works
	lac u3
	mmse
	lac cwrit
	mmlc
	mmrs
	dac swl
	lac csrch
	mmlc
	jms poll
	mmrd
	dac b3
	lac cstop
	mmlc
/ drive 4 (no tape) and unit field 0 (no drive): select errors
	lac u4
	mmse
	lac csrch
	mmlc
	mmrs
	dac sua
	cla
	mmse
	lac csrch
	mmlc
	mmrs
	dac sinv
/ drive 5: search to block 3, reverse, deselect at speed: off the reel
	lac u5
	mmse
	lac csrch
	mmlc
	lac k3
	jms find
	lac crsrch
	mmlc
	jms poll
	mmrd
	dac b5
	lac u1			/ drive 5 is at speed in reverse: runs off
	mmse
	lac u5			/ select it again (drive 1 is stopped)
	mmse
	cla			/ wait for the select error, at most 2^18 polls
	dac cnt
o1,	mmrs
	dac t
	and errm
	sza
	jmp o2
	isz cnt
	jmp o1
	hlt
o2,	lac t
	dac sofr
	lac csrch		/ now unattached: select error again
	mmlc
	mmrs
	dac sofr2
/ drive 0 moving forward; drive 1 selected while drive 0 accelerates
/ (drive 0 is bound for the end of the tape); drive 1 moving; CAF
	lac u0
	mmse
	lac cmove
	mmlc
	law -100
	dac cnt
	isz cnt
	jmp .-1
	lac u1
	mmse
	lac cmove
	mmlc
	law -2000
	dac cnt
	isz cnt
	jmp .-1
	caf
	mmrs
	dac scaf
	lac u0
	mmse
	jms stop
	mmrs
	dac sst0
	lac u1
	mmse
	jms stop
	mmrs
	dac sst1
end,	hlt
/ find: AC = block number; poll until the block number flag shows it
find,	0
	dac tgt
f1,	jms poll
	mmrd
	sad tgt
	jmp i find
	jmp f1
/ wblk: AC = address of 256 words; switch to write and write one block
wblk,	0
	dac ptr
	lac cwrit
	mmlc
w1,	jms poll
	and befm
	sza
	jmp i wblk
	lac i ptr
	mmwr
	isz ptr
	jmp w1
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
u0,	100000
u1,	10000
u3,	30000
u4,	40000
u5,	50000
csrch,	41
cwrit,	43
cstop,	0
crsrch,	61
cread,	42
cmove,	40
k1,	1
k3,	3
k5,	5
k7,	7
k11,	11
k777,	777
k1377,	1377
k1001,	1001
k2003,	2003
pa,	1000
pb,	1400
pr,	2000
befm,	200000
errm,	100000
gom,	4000
t,	0
cnt,	0
tgt,	0
ptr,	0
swl,	0
b3,	0
sua,	0
sinv,	0
b5,	0
sofr,	0
sofr2,	0
scaf,	0
sst0,	0
sst1,	0
