/ real-time clock: location 7 counts line ticks while clon is in effect;
/ the overflow from 777777 sets the flag, which interrupts. clof stops it.
*0
	0
	jmp hand
*7
	777775
*100
start go
go,	clon
	ion
w,	lac done
	sna
	jmp w
	hlt
hand,	clsf
	hlt
	clof
	isz done
	ion
	jmp i 0
done,	0
