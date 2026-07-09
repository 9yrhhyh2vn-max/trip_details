# Travel Wall

A small live post app where everyone connected to the same hosted URL sees posts, likes, and replies update in real time.

## Run locally

```sh
ruby server.rb
```

Open `http://localhost:4567`.

## Share it worldwide

Deploy this folder to any public server that can run Ruby, then open the public URL. For public hosting, set `BIND=0.0.0.0`. The app also uses the `PORT` environment variable when your host provides one.

Examples:

```sh
BIND=0.0.0.0 PORT=8080 ruby server.rb
```

All visitors must use the same deployed URL to see and interact with the same live feed.

## Deploy on Render

1. Upload this folder to a GitHub repo.
2. In Render, create a new Blueprint from that repo.
3. Render will read `render.yaml` and create the web service.
4. Open the Render URL on your phone, then add it to the home screen.

This version stores posts in `posts.json`. That is fine for a first public test, but a real long-term app should use a database so posts survive host resets.
