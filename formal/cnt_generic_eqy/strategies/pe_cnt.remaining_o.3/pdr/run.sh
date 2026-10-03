STATUS=ERROR
sby -f pe_cnt.remaining_o.3.sby > /dev/null && STATUS=$(awk '{print $1}' pe_cnt.remaining_o.3/status)
echo $STATUS > status
case $STATUS in
    PASS)
        echo "Proved equivalence of partition 'pe_cnt.remaining_o.3' using strategy 'pdr'"
    ;;
    FAIL)
        echo "Could not prove equivalence of partition 'pe_cnt.remaining_o.3' using strategy 'pdr': partitions not equivalent"
    ;;
    UNKNOWN)
        echo "Could not prove equivalence of partition 'pe_cnt.remaining_o.3' using strategy 'pdr': equivalence unknown"
    ;;
    TIMEOUT)
        echo "Could not prove equivalence of partition 'pe_cnt.remaining_o.3' using strategy 'pdr': timeout"
    ;;
    *)
        cat pe_cnt.remaining_o.3/ERROR 2> /dev/null
        echo "Execution of strategy 'pdr' on partition 'pe_cnt.remaining_o.3' encountered an error."
        echo "More details can be found in 'cnt_generic_eqy/strategies/pe_cnt.remaining_o.3/pdr/pe_cnt.remaining_o.3/logfile.txt'."
        exit 1
    ;;
esac
exit 0

