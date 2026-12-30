set pagination off
set disable-randomization off
set $seq=0
set $closed=0
set $restore=0
catch syscall write
commands
  silent
  if $rax == -38 && $rdi > 2
    if $seq == 0
      set $initial = $rsi
    end
    printf "request %d offset=%ld remaining=%ld\n", $seq, $rsi-$initial, $rdx
    set $original=$rdx
    set $restore=1
    if $zero_second == 1 && $seq == 1
      set $rdx = 0
    else
      if $rdx > 2
        set $rdx = 2
      end
    end
    set $seq = $seq + 1
  else
    if $restore == 1
      set $rdx=$original
      set $restore=0
    end
  end
  continue
end
catch syscall close
commands
  silent
  if $rax == -38 && $seq > 0
    set $closed=$closed+1
  end
  continue
end
run
printf "exit=%d writes=%d closes=%d\n", $_exitcode, $seq, $closed
