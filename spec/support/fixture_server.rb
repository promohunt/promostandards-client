require "socket"
require "uri"
require "zlib"
require "stringio"

# A small HTTP server for the tests. It serves the XML files in spec/fixtures and records each request.
# The tests use it to send real requests through Savon, so that the request XML and the parsed response are both checked.
class FixtureServer
  FIXTURES = File.expand_path("../fixtures", __dir__)
  Request = Struct.new(:request_line, :headers, :body)

  attr_reader :requests

  def initialize
    @server = TCPServer.new("127.0.0.1", 0)
    @requests = []
    @thread = Thread.new { serve }
  end

  def port
    @server.addr[1]
  end

  # Options: status (HTTP status), gzip (compress the body), content_type.
  def url(fixture, **options)
    query = options.empty? ? "" : "?#{URI.encode_www_form(options)}"
    "http://127.0.0.1:#{port}/#{fixture}#{query}"
  end

  def reset
    @requests.clear
  end

  def stop
    @thread.kill
    @server.close
  end

  private

  def serve
    loop do
      socket = @server.accept
      begin
        request = read_request(socket)
        @requests << request
        respond(socket, request)
      ensure
        socket.close
      end
    end
  rescue IOError
    nil
  end

  def read_request(socket)
    head = +""
    head << socket.readpartial(4096) until head.include?("\r\n\r\n")
    header_text, body = head.split("\r\n\r\n", 2)
    lines = header_text.split("\r\n")
    request_line = lines.shift
    headers = lines.to_h { |line| key, value = line.split(": ", 2); [key.downcase, value] }
    body ||= +""
    body << socket.readpartial(4096) while body.bytesize < headers["content-length"].to_i
    Request.new(request_line, headers, body.force_encoding("UTF-8"))
  end

  def respond(socket, request)
    uri = URI.parse(request.request_line.split(" ")[1])
    options = URI.decode_www_form(uri.query.to_s).to_h
    body = File.binread(File.join(FIXTURES, File.basename(uri.path)))
    headers = ["Content-Type: #{options["content_type"] || "text/xml; charset=utf-8"}", "Connection: close"]
    if options["gzip"]
      io = StringIO.new("".b)
      Zlib::GzipWriter.wrap(io) { |gz| gz.write(body) }
      body = io.string
      headers << "Content-Encoding: gzip"
    end
    headers << "Content-Length: #{body.bytesize}"
    socket.write("HTTP/1.1 #{options["status"] || 200} X\r\n#{headers.join("\r\n")}\r\n\r\n")
    socket.write(body)
  end
end
