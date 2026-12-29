import csv, os, tkinter as tk
from tkinter import messagebox

def save():
    files = [e for e in os.scandir(".") if e.is_file()]
    with open("list.csv", "w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f)
        w.writerow(["name", "size"])
        for e in files:
            w.writerow([e.name, e.stat().st_size])
    messagebox.showinfo("List files", f"{len(files)} files")

root = tk.Tk()
root.title("List files")
root.geometry("240x100")
tk.Button(root, text="Save list.csv", command=save).place(x=60, y=30, width=120, height=32)
root.mainloop()
