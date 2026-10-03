.DEFAULT_GOAL := all

strategies/pe_cnt.start_reject_o/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.start_reject_o'.."
	@bash -c "cd strategies/pe_cnt.start_reject_o/sat; source run.sh"

strategies/pe_cnt.start_reject_o/pdr/status: strategies/pe_cnt.start_reject_o/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.start_reject_o'.."; \
		bash -c "cd strategies/pe_cnt.start_reject_o/pdr; source run.sh"; \
	fi

strategies/pe_cnt.start_accept_o/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.start_accept_o'.."
	@bash -c "cd strategies/pe_cnt.start_accept_o/sat; source run.sh"

strategies/pe_cnt.start_accept_o/pdr/status: strategies/pe_cnt.start_accept_o/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.start_accept_o'.."; \
		bash -c "cd strategies/pe_cnt.start_accept_o/pdr; source run.sh"; \
	fi

strategies/pe_cnt.remaining_q/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.remaining_q'.."
	@bash -c "cd strategies/pe_cnt.remaining_q/sat; source run.sh"

strategies/pe_cnt.remaining_q/pdr/status: strategies/pe_cnt.remaining_q/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.remaining_q'.."; \
		bash -c "cd strategies/pe_cnt.remaining_q/pdr; source run.sh"; \
	fi

strategies/pe_cnt.remaining_o.5/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.remaining_o.5'.."
	@bash -c "cd strategies/pe_cnt.remaining_o.5/sat; source run.sh"

strategies/pe_cnt.remaining_o.5/pdr/status: strategies/pe_cnt.remaining_o.5/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.remaining_o.5'.."; \
		bash -c "cd strategies/pe_cnt.remaining_o.5/pdr; source run.sh"; \
	fi

strategies/pe_cnt.remaining_o.4/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.remaining_o.4'.."
	@bash -c "cd strategies/pe_cnt.remaining_o.4/sat; source run.sh"

strategies/pe_cnt.remaining_o.4/pdr/status: strategies/pe_cnt.remaining_o.4/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.remaining_o.4'.."; \
		bash -c "cd strategies/pe_cnt.remaining_o.4/pdr; source run.sh"; \
	fi

strategies/pe_cnt.remaining_o.3/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.remaining_o.3'.."
	@bash -c "cd strategies/pe_cnt.remaining_o.3/sat; source run.sh"

strategies/pe_cnt.remaining_o.3/pdr/status: strategies/pe_cnt.remaining_o.3/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.remaining_o.3'.."; \
		bash -c "cd strategies/pe_cnt.remaining_o.3/pdr; source run.sh"; \
	fi

strategies/pe_cnt.remaining_o.2/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.remaining_o.2'.."
	@bash -c "cd strategies/pe_cnt.remaining_o.2/sat; source run.sh"

strategies/pe_cnt.remaining_o.2/pdr/status: strategies/pe_cnt.remaining_o.2/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.remaining_o.2'.."; \
		bash -c "cd strategies/pe_cnt.remaining_o.2/pdr; source run.sh"; \
	fi

strategies/pe_cnt.remaining_o.1/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.remaining_o.1'.."
	@bash -c "cd strategies/pe_cnt.remaining_o.1/sat; source run.sh"

strategies/pe_cnt.remaining_o.1/pdr/status: strategies/pe_cnt.remaining_o.1/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.remaining_o.1'.."; \
		bash -c "cd strategies/pe_cnt.remaining_o.1/pdr; source run.sh"; \
	fi

strategies/pe_cnt.remaining_o.0/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.remaining_o.0'.."
	@bash -c "cd strategies/pe_cnt.remaining_o.0/sat; source run.sh"

strategies/pe_cnt.remaining_o.0/pdr/status: strategies/pe_cnt.remaining_o.0/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.remaining_o.0'.."; \
		bash -c "cd strategies/pe_cnt.remaining_o.0/pdr; source run.sh"; \
	fi

strategies/pe_cnt.event_accept_o/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.event_accept_o'.."
	@bash -c "cd strategies/pe_cnt.event_accept_o/sat; source run.sh"

strategies/pe_cnt.event_accept_o/pdr/status: strategies/pe_cnt.event_accept_o/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.event_accept_o'.."; \
		bash -c "cd strategies/pe_cnt.event_accept_o/pdr; source run.sh"; \
	fi

strategies/pe_cnt.done_o/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.done_o'.."
	@bash -c "cd strategies/pe_cnt.done_o/sat; source run.sh"

strategies/pe_cnt.done_o/pdr/status: strategies/pe_cnt.done_o/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.done_o'.."; \
		bash -c "cd strategies/pe_cnt.done_o/pdr; source run.sh"; \
	fi

strategies/pe_cnt.active_q/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.active_q'.."
	@bash -c "cd strategies/pe_cnt.active_q/sat; source run.sh"

strategies/pe_cnt.active_q/pdr/status: strategies/pe_cnt.active_q/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.active_q'.."; \
		bash -c "cd strategies/pe_cnt.active_q/pdr; source run.sh"; \
	fi

strategies/pe_cnt.active_o/sat/status:
	@echo "Running strategy 'sat' on 'pe_cnt.active_o'.."
	@bash -c "cd strategies/pe_cnt.active_o/sat; source run.sh"

strategies/pe_cnt.active_o/pdr/status: strategies/pe_cnt.active_o/sat/status
	@if grep PASS $^ >/dev/null ; then \
		echo "PASS (cached)" > $@; \
	elif grep FAIL $^ >/dev/null ; then \
		echo "FAIL (cached)" > $@; \
	else \
		echo "Running strategy 'pdr' on 'pe_cnt.active_o'.."; \
		bash -c "cd strategies/pe_cnt.active_o/pdr; source run.sh"; \
	fi

.PHONY: all summary
all: strategies/pe_cnt.active_o/pdr/status strategies/pe_cnt.active_q/pdr/status strategies/pe_cnt.done_o/pdr/status strategies/pe_cnt.event_accept_o/pdr/status strategies/pe_cnt.remaining_o.0/pdr/status strategies/pe_cnt.remaining_o.1/pdr/status strategies/pe_cnt.remaining_o.2/pdr/status strategies/pe_cnt.remaining_o.3/pdr/status strategies/pe_cnt.remaining_o.4/pdr/status strategies/pe_cnt.remaining_o.5/pdr/status strategies/pe_cnt.remaining_q/pdr/status strategies/pe_cnt.start_accept_o/pdr/status strategies/pe_cnt.start_reject_o/pdr/status
	$(MAKE) -f strategies.mk summary
summary:
	@rc=0 ; \
	while read f; do \
		p=$${f#strategies/} ; p=$${p%/*/status} ; \
		if grep -q "PASS" $$f ; then \
			echo "* Successfully proved equivalence of partition $$p" ; \
		else \
			echo "* Failed to prove equivalence of partition $$p" ; rc=1 ; \
		fi ; \
	done < summary_targets.list ; \
	if [ "$$rc" -eq 0 ] ; then \
		echo "* Successfully proved designs equivalent" ; \
	fi
