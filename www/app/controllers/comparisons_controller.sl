class ComparisonsController < Controller
  def scene
    name = req["params"]["name"]
    return render_json({"error": "Unknown scene"}, 404) unless Demos.names().includes?(name)

    program = name == "scribe" ? "letter" : Demos.open(name)["program"]
    return render_json({"available": false}) unless File.exists("native/#{program}.json")

    lib = Zeus.load(program)
    start = clock()
    output = lib.sample()
    ms = (clock() - start) * 1000
    render_json({
      "available": true,
      "ms": ms,
      "values": name == "scribe" ? output : output.to_base64
    })
  end

  def run
    kind = req["params"]["kind"]
    args = Workshop.inputs(kind, req["query"])
    return render_json({"error": "Unknown example"}, 404) if args.nil?

    result = {"args": args}
    if kind == "traffic"
      start = clock()
      result["reference"] = Workshop.traffic(args[0], args[1], args[2])
      result["soli"] = (clock() - start) * 1000
    end
    if File.exists("native/workshop.json")
      lib = Zeus.load("workshop")
      start = clock()
      result["values"] = Workshop.compute(lib, kind, args)
      result["ms"] = (clock() - start) * 1000
    end
    render_json(result)
  end
end
