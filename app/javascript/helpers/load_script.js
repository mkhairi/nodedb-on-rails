// Loads a classic script once per page load. The vendored chart, map and 3D
// libraries are UMD files that set a global, so they load as plain scripts.
const loading = new Map()

export function loadScript(url) {
  if (!loading.has(url)) {
    loading.set(url, new Promise((resolve, reject) => {
      const script = document.createElement("script")
      script.src = url
      script.onload = () => resolve()
      script.onerror = () => {
        loading.delete(url)
        script.remove()
        reject(new Error(`${url} did not load`))
      }
      document.head.append(script)
    }))
  }
  return loading.get(url)
}
