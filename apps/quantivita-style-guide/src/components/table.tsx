export function DataTable<T extends Record<string, string>>({ columns, rows }: { columns: { key: keyof T; label: string }[]; rows: T[] }) {
  return (
    <div className="qv-card" style={{ padding: 0, overflowX: 'auto' }}>
      <table className="qv-table">
        <thead>
          <tr>
            {columns.map((c) => (
              <th key={String(c.key)}>{c.label}</th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((row, i) => (
            <tr key={i}>
              {columns.map((c) => (
                <td key={String(c.key)}>{row[c.key]}</td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}
