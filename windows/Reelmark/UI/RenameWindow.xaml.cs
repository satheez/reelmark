using System.Windows;

namespace Reelmark.UI
{
    public partial class RenameWindow : Window
    {
        RenameWindow(string current)
        {
            InitializeComponent();
            NameBox.Text = current;
            Loaded += (s, e) =>
            {
                NameBox.Focus();
                NameBox.SelectAll();
            };
        }

        /// <summary>Asks for a new name; null if cancelled.</summary>
        public static string Ask(Window owner, string current)
        {
            var dialog = new RenameWindow(current) { Owner = owner };
            return dialog.ShowDialog() == true ? dialog.NameBox.Text.Trim() : null;
        }

        void OnRename(object sender, RoutedEventArgs e) => DialogResult = true;
    }
}
