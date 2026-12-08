using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using KPAttendance.Windows.ViewModels;

namespace KPAttendance.Windows.Views;

public partial class SignInView : UserControl
{
    private bool _showPassword;

    public SignInView()
    {
        InitializeComponent();
        Loaded += (_, _) =>
        {
            if (DataContext is MainViewModel vm &&
                string.IsNullOrEmpty(UsernameBox.Text) &&
                !string.IsNullOrEmpty(vm.SavedUsername))
            {
                UsernameBox.Text = vm.SavedUsername;
            }
        };
    }

    private string CurrentPassword => _showPassword ? VisiblePasswordInput.Text : PasswordInput.Password;

    private void OnTogglePasswordClick(object sender, RoutedEventArgs e)
    {
        _showPassword = !_showPassword;
        if (_showPassword)
        {
            VisiblePasswordInput.Text = PasswordInput.Password;
            PasswordInput.Visibility = Visibility.Collapsed;
            VisiblePasswordInput.Visibility = Visibility.Visible;
            TogglePasswordBtn.Content = "🙈";
        }
        else
        {
            PasswordInput.Password = VisiblePasswordInput.Text;
            VisiblePasswordInput.Visibility = Visibility.Collapsed;
            PasswordInput.Visibility = Visibility.Visible;
            TogglePasswordBtn.Content = "👁";
        }
    }

    private void OnInputKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter)
        {
            _ = SubmitAsync();
        }
    }

    private void OnSignInClick(object sender, RoutedEventArgs e) => _ = SubmitAsync();

    private async Task SubmitAsync()
    {
        if (DataContext is not MainViewModel vm || vm.IsLoading) return;
        await vm.SignInAsync(UsernameBox.Text, CurrentPassword);
    }

    private void OnLogoutBrowserClick(object sender, RoutedEventArgs e)
    {
        Process.Start(new ProcessStartInfo("https://kp.christuniversity.in/KnowledgePro/LogoutAction.do?method=logout")
        {
            UseShellExecute = true
        });
    }
}
