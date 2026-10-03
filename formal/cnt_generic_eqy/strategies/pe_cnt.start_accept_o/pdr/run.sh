STATUS=ERROR
sby -f pe_cnt.start_accept_o.sby > /dev/null && STATUS=$(awk '{print $1}' pe_cnt.start_accept_o/status)
echo $STATUS > status
case $STATUS in
    PASS)
        echo "Proved equivalence of partition 'pe_cnt.start_accept_o' using strategy 'pdr'"
    ;;
    FAIL)
        echo "Could not prove equivalence of partition 'pe_cnt.start_accept_o' using strategy 'pdr': partitions not equivalent"
    ;;
    UNKNOWN)
        echo "Could not prove equivalence of partition 'pe_cnt.start_accept_o' using strategy 'pdr': equivalence unknown"
    ;;
    TIMEOUT)
        echo "Could not prove equivalence of partition 'pe_cnt.start_accept_o' using strategy 'pdr': timeout"
    ;;
    *)
        cat pe_cnt.start_accept_o/ERROR 2> /dev/null
        echo "Execution of strategy 'pdr' on partition 'pe_cnt.start_accept_o' encountered an error."
        echo "More details can be found in 'cnt_generic_eqy/strategies/pe_cnt.start_accept_o/pdr/pe_cnt.start_accept_o/logfile.txt'."
        exit 1
    ;;
esac
exit 0

