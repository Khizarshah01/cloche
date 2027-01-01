// The film starts by itself, silent, and a click pauses it. It stays a still picture for people who asked for less motion.
const film = document.querySelector('.film'), picture = film.querySelector('img'), button = film.querySelector('button')
const video = Object.assign(document.createElement('video'), { muted: true, loop: true, playsInline: true })
video.setAttribute('aria-hidden', 'true')
let paused = matchMedia('(prefers-reduced-motion: reduce)').matches

function update() {
  button.ariaLabel = paused ? 'Play the film' : 'Pause the film'
  button.toggleAttribute('data-paused', paused)
  if (paused) return video.pause()
  const source = picture.currentSrc.replace(/webp$/, 'mp4')      // the wide film, or the tall one on a phone
  if (video.src !== source) video.src = source
  video.play().catch(error => { if (error.name === 'NotAllowedError') { paused = true; update() } })
}
video.addEventListener('playing', () => picture.after(video), { once: true })
button.addEventListener('click', () => { paused = !paused; update() })
picture.addEventListener('load', update)
button.hidden = false
if (picture.complete) update()
