STATUS=ERROR
sby -f pe_cnt.remaining_q.sby > /dev/null && STATUS=$(awk '{print $1}' pe_cnt.remaining_q/status)
echo $STATUS > status
case $STATUS in
    PASS)
        echo "Proved equivalence of partition 'pe_cnt.remaining_q' using strategy 'pdr'"
    ;;
    FAIL)
        echo "Could not prove equivalence of partition 'pe_cnt.remaining_q' using strategy 'pdr': partitions not equivalent"
    ;;
    UNKNOWN)
        echo "Could not prove equivalence of partition 'pe_cnt.remaining_q' using strategy 'pdr': equivalence unknown"
    ;;
    TIMEOUT)
        echo "Could not prove equivalence of partition 'pe_cnt.remaining_q' using strategy 'pdr': timeout"
    ;;
    *)
        cat pe_cnt.remaining_q/ERROR 2> /dev/null
        echo "Execution of strategy 'pdr' on partition 'pe_cnt.remaining_q' encountered an error."
        echo "More details can be found in 'cnt_generic_eqy/strategies/pe_cnt.remaining_q/pdr/pe_cnt.remaining_q/logfile.txt'."
        exit 1
    ;;
esac
exit 0

