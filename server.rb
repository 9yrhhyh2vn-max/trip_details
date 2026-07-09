require "json"
require "securerandom"
require "socket"
require "time"
require "uri"

ROOT = File.expand_path(__dir__)
PUBLIC_ROOT = File.join(ROOT, "public")
DATA_FILE = File.join(ROOT, "posts.json")
PORT = Integer(ENV.fetch("PORT", "4567"))
BIND = ENV.fetch("BIND", ENV["RENDER"].nil? ? "127.0.0.1" : "0.0.0.0")

$state_mutex = Mutex.new
$clients_mutex = Mutex.new
$clients = []

def default_posts
  [
    {
      "id" => SecureRandom.uuid,
      "author" => "Maya",
      "message" => "First sunrise from the coast. Drop your favorite travel memory below.",
      "image" => "https://images.unsplash.com/photo-1500530855697-b586d89ba3ee?auto=format&fit=crop&w=1400&q=80",
      "likes" => 2,
      "created_at" => Time.now.utc.iso8601,
      "comments" => [
        {
          "id" => SecureRandom.uuid,
          "author" => "Jordan",
          "message" => "This view feels like the start of a good story.",
          "created_at" => Time.now.utc.iso8601
        }
      ]
    }
  ]
end

def load_posts
  return default_posts unless File.exist?(DATA_FILE)

  JSON.parse(File.read(DATA_FILE))
rescue JSON::ParserError
  default_posts
end

def save_posts(posts)
  File.write(DATA_FILE, JSON.pretty_generate(posts))
end

$posts = load_posts

def clean_text(value, fallback)
  text = value.to_s.strip
  text.empty? ? fallback : text[0, 500]
end

def snapshot
  $state_mutex.synchronize { Marshal.load(Marshal.dump($posts)) }
end

def status_text(status)
  {
    200 => "OK",
    201 => "Created",
    404 => "Not Found",
    405 => "Method Not Allowed",
    422 => "Unprocessable Content",
    500 => "Internal Server Error"
  }.fetch(status, "OK")
end

def write_response(socket, status, body, content_type = "application/json")
  body = body.is_a?(String) ? body : JSON.generate(body)
  socket.write("HTTP/1.1 #{status} #{status_text(status)}\r\n")
  socket.write("Content-Type: #{content_type}\r\n")
  socket.write("Content-Length: #{body.bytesize}\r\n")
  socket.write("Cache-Control: no-store\r\n")
  socket.write("Connection: close\r\n\r\n")
  socket.write(body)
end

def json_response(socket, status, body)
  write_response(socket, status, body, "application/json")
end

def read_request(socket)
  request_line = socket.gets
  return nil unless request_line

  method, target, _version = request_line.split(" ")
  headers = {}

  while (line = socket.gets)
    line = line.chomp
    break if line.empty?

    key, value = line.split(":", 2)
    headers[key.downcase] = value.to_s.strip if key
  end

  length = headers.fetch("content-length", "0").to_i
  body = length.positive? ? socket.read(length).to_s : ""
  uri = URI.parse(target)
  { method: method, path: uri.path, headers: headers, body: body }
end

def read_json(body)
  JSON.parse(body.to_s)
rescue JSON::ParserError
  {}
end

def broadcast(event, payload)
  data = "event: #{event}\ndata: #{JSON.generate(payload)}\n\n"
  stale_clients = []

  $clients_mutex.synchronize do
    $clients.each do |client|
      begin
        client.write(data)
      rescue IOError, Errno::EPIPE, Errno::ECONNRESET
        stale_clients << client
      end
    end
    stale_clients.each { |client| $clients.delete(client) }
  end
end

def handle_posts(socket, request)
  method = request[:method]
  path = request[:path]

  if method == "GET" && path == "/api/posts"
    json_response(socket, 200, { "posts" => snapshot })
  elsif method == "POST" && path == "/api/posts"
    payload = read_json(request[:body])
    post = {
      "id" => SecureRandom.uuid,
      "author" => clean_text(payload["author"], "Guest"),
      "message" => clean_text(payload["message"], ""),
      "image" => payload["image"].to_s.strip[0, 1000],
      "likes" => 0,
      "created_at" => Time.now.utc.iso8601,
      "comments" => []
    }

    return json_response(socket, 422, { "error" => "Please write something first." }) if post["message"].empty?

    $state_mutex.synchronize do
      $posts.unshift(post)
      save_posts($posts)
    end

    broadcast("posts", { "posts" => snapshot })
    json_response(socket, 201, { "post" => post })
  elsif method == "POST" && path.match?(%r{\A/api/posts/[^/]+/comments\z})
    post_id = path.split("/")[3]
    payload = read_json(request[:body])
    comment = {
      "id" => SecureRandom.uuid,
      "author" => clean_text(payload["author"], "Guest"),
      "message" => clean_text(payload["message"], ""),
      "created_at" => Time.now.utc.iso8601
    }

    return json_response(socket, 422, { "error" => "Please write a reply first." }) if comment["message"].empty?

    found = false
    $state_mutex.synchronize do
      post = $posts.find { |item| item["id"] == post_id }
      if post
        post["comments"] << comment
        save_posts($posts)
        found = true
      end
    end

    if found
      broadcast("posts", { "posts" => snapshot })
      json_response(socket, 201, { "comment" => comment })
    else
      json_response(socket, 404, { "error" => "Post not found" })
    end
  elsif method == "POST" && path.match?(%r{\A/api/posts/[^/]+/like\z})
    post_id = path.split("/")[3]
    found = false

    $state_mutex.synchronize do
      post = $posts.find { |item| item["id"] == post_id }
      if post
        post["likes"] = post["likes"].to_i + 1
        save_posts($posts)
        found = true
      end
    end

    if found
      broadcast("posts", { "posts" => snapshot })
      json_response(socket, 200, { "ok" => true })
    else
      json_response(socket, 404, { "error" => "Post not found" })
    end
  else
    json_response(socket, 405, { "error" => "Method not allowed" })
  end
end

def handle_health(socket)
  json_response(socket, 200, { "ok" => true })
end

def content_type(path)
  case File.extname(path)
  when ".html" then "text/html; charset=utf-8"
  when ".css" then "text/css; charset=utf-8"
  when ".js" then "text/javascript; charset=utf-8"
  when ".json" then "application/json"
  when ".webmanifest" then "application/manifest+json"
  when ".svg" then "image/svg+xml"
  when ".png" then "image/png"
  when ".jpg", ".jpeg" then "image/jpeg"
  else "application/octet-stream"
  end
end

def serve_static(socket, path)
  clean_path = URI.decode_www_form_component(path == "/" ? "/index.html" : path)
  file_path = File.expand_path(File.join(PUBLIC_ROOT, clean_path))

  unless file_path.start_with?(PUBLIC_ROOT) && File.file?(file_path)
    return write_response(socket, 404, "Not found", "text/plain; charset=utf-8")
  end

  write_response(socket, 200, File.binread(file_path), content_type(file_path))
end

def handle_events(socket)
  socket.write("HTTP/1.1 200 OK\r\n")
  socket.write("Content-Type: text/event-stream\r\n")
  socket.write("Cache-Control: no-cache\r\n")
  socket.write("Connection: keep-alive\r\n\r\n")
  socket.write("event: posts\ndata: #{JSON.generate({ "posts" => snapshot })}\n\n")

  $clients_mutex.synchronize { $clients << socket }
  loop do
    sleep 15
    socket.write(": keepalive\n\n")
  end
rescue IOError, Errno::EPIPE, Errno::ECONNRESET
ensure
  $clients_mutex.synchronize { $clients.delete(socket) }
  socket.close unless socket.closed?
end

server = TCPServer.new(BIND, PORT)
puts "Live app running at http://#{BIND == "0.0.0.0" ? "localhost" : BIND}:#{PORT}"

trap("INT") { exit }
trap("TERM") { exit }

loop do
  socket = server.accept
  Thread.new(socket) do |client|
    begin
      request = read_request(client)
      if request.nil?
        client.close
      elsif request[:path] == "/health"
        handle_health(client)
        client.close unless client.closed?
      elsif request[:path] == "/events"
        handle_events(client)
      elsif request[:path].start_with?("/api/posts")
        handle_posts(client, request)
        client.close unless client.closed?
      else
        serve_static(client, request[:path])
        client.close unless client.closed?
      end
    rescue IOError, Errno::EPIPE, Errno::ECONNRESET
      client.close unless client.closed?
    rescue StandardError => error
      warn "#{error.class}: #{error.message}"
      json_response(client, 500, { "error" => "Something went wrong" }) unless client.closed?
      client.close unless client.closed?
    end
  end
end
