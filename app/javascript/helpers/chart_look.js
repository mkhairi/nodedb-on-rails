// ApexCharts options for the current theme. A chart passes them to
// updateOptions again on themechange.
export function chartLook() {
  const dark = document.documentElement.classList.contains("dark")
  return {
    theme: { mode: dark ? "dark" : "light" },
    chart: { background: "transparent", foreColor: dark ? "#a1a1aa" : "#52525b" },
    grid: { borderColor: dark ? "rgba(255,255,255,0.12)" : "#e5e7eb" },
    tooltip: { theme: dark ? "dark" : "light" }
  }
}
