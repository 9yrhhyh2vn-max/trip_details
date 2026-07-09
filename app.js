const feed = document.querySelector("#feed");
const count = document.querySelector("#count");
const postForm = document.querySelector("#post-form");
const template = document.querySelector("#post-template");
const connection = document.querySelector("#connection");

let posts = [];

function formatTime(value) {
  return new Intl.DateTimeFormat(undefined, {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit"
  }).format(new Date(value));
}

function fallbackImage(index) {
  const images = [
    "https://images.unsplash.com/photo-1469854523086-cc02fe5d8800?auto=format&fit=crop&w=1200&q=80",
    "https://images.unsplash.com/photo-1476514525535-07fb3b4ae5f1?auto=format&fit=crop&w=1200&q=80",
    "https://images.unsplash.com/photo-1500534314209-a25ddb2bd429?auto=format&fit=crop&w=1200&q=80"
  ];
  return images[index % images.length];
}

function render() {
  feed.replaceChildren();
  count.textContent = `${posts.length} ${posts.length === 1 ? "post" : "posts"}`;

  posts.forEach((post, index) => {
    const node = template.content.firstElementChild.cloneNode(true);
    const image = node.querySelector(".post-image");
    const author = node.querySelector(".post-author");
    const time = node.querySelector(".post-time");
    const message = node.querySelector(".post-message");
    const likeButton = node.querySelector(".like-button");
    const comments = node.querySelector(".comments");
    const commentForm = node.querySelector(".comment-form");

    image.src = post.image || fallbackImage(index);
    image.alt = post.message ? `Shared photo for ${post.author}'s post` : "";
    author.textContent = post.author;
    time.textContent = formatTime(post.created_at);
    time.dateTime = post.created_at;
    message.textContent = post.message;
    likeButton.textContent = `Like ${post.likes || 0}`;

    likeButton.addEventListener("click", async () => {
      likeButton.disabled = true;
      await fetch(`/api/posts/${post.id}/like`, { method: "POST" });
      likeButton.disabled = false;
    });

    (post.comments || []).forEach((comment) => {
      const item = document.createElement("div");
      item.className = "comment";
      const strong = document.createElement("strong");
      strong.textContent = `${comment.author}: `;
      item.append(strong, document.createTextNode(comment.message));
      comments.append(item);
    });

    commentForm.addEventListener("submit", async (event) => {
      event.preventDefault();
      const formData = new FormData(commentForm);
      const messageText = String(formData.get("message") || "").trim();
      if (!messageText) return;

      commentForm.querySelector("button").disabled = true;
      await fetch(`/api/posts/${post.id}/comments`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          author: String(formData.get("author") || "").trim(),
          message: messageText
        })
      });
      commentForm.reset();
      commentForm.querySelector("button").disabled = false;
    });

    feed.append(node);
  });
}

async function loadPosts() {
  const response = await fetch("/api/posts");
  const data = await response.json();
  posts = data.posts || [];
  render();
}

function connectLiveFeed() {
  const events = new EventSource("/events");

  events.addEventListener("open", () => {
    connection.textContent = "Live for everyone";
  });

  events.addEventListener("posts", (event) => {
    const data = JSON.parse(event.data);
    posts = data.posts || [];
    render();
  });

  events.addEventListener("error", () => {
    connection.textContent = "Reconnecting live...";
  });
}

postForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  const formData = new FormData(postForm);
  const message = String(formData.get("message") || "").trim();
  if (!message) return;

  postForm.querySelector("button").disabled = true;
  await fetch("/api/posts", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      author: String(formData.get("author") || "").trim(),
      message,
      image: String(formData.get("image") || "").trim()
    })
  });
  postForm.reset();
  postForm.querySelector("button").disabled = false;
});

loadPosts();
connectLiveFeed();

if ("serviceWorker" in navigator) {
  navigator.serviceWorker.register("/service-worker.js").catch(() => {});
}
