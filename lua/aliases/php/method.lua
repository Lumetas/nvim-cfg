lex = require 'lex'


lex.register("f;{props};{name};", function (args) 
	words = ""

	if string.find(args.props, "pub", 1, true) then
		words = words .. "public "
	end

	if string.find(args.props, "priv", 1, true) then
		words = words .. "private "
	end

	if string.find(args.props, "prot", 1, true) then
		words = words .. "protected "
	end

	if string.find(args.props, "st", 1, true) then
		words = words .. "static "
	end

	return words .. "function " .. args.name .. "(%cursor:0%)\n\t\\{\n\t\t%cursor:1%\n\t\\}"


end, "php")



