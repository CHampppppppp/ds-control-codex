// One window of the Agent's marks: the page that opened it draws in it (main.ts).
import './pick.css'

;(window.opener as Window | null)?.__dsPart?.(location.hash.slice(1), window)
