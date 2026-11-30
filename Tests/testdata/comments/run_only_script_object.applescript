on make_counter(start)
	-- lost: a run-only script keeps no comment of a handler
	script counter -- kept: on the script line
		-- kept: first in the object
		property n : start -- kept: on a property

		(* kept: before a handler *)
		on bump() -- kept: on the handler line
			-- kept: first in the handler
			set n to n + 1
			return n -- kept: on a statement
		end bump -- kept: after the handler

		# kept: last in the object
	end script -- lost: after the object
	return counter
end make_counter
